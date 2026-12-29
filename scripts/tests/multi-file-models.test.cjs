const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { pathToFileURL } = require("node:url");
const { findMultiFileModel, buildModelArgs, describeMissingComponents, componentsDir } = require("../server/multi-file-models.cjs");

const root = path.resolve(__dirname, "..", "..");
const MODEL = "qwen-image-2.1-omni-v0.2-Q4_K_M.gguf";

function withModels(files, run) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "pls-models-"));
  try {
    fs.mkdirSync(componentsDir(dir));
    files.forEach((file) => fs.writeFileSync(path.join(componentsDir(dir), file), ""));
    run(dir);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

test("only Qwen Image 2.1 is treated as a multi-file model", () => {
  assert.ok(findMultiFileModel(MODEL));
  for (const other of ["qwen-image-Q8_0.gguf", "qwen2.5-coder-0.5b-instruct-q4_k_m.gguf", "CyberRealistic_V8_FP16.safetensors", "flux1-dev.gguf"]) {
    assert.equal(findMultiFileModel(other), null, other);
  }
});

test("single-file checkpoints still launch with --model", () => {
  assert.deepEqual(buildModelArgs("/m/sd15.safetensors", "/m"), ["--model", "/m/sd15.safetensors"]);
});

test("Qwen launches with its companion files", () => {
  withModels(["Qwen3VL-8B-Instruct-Q4_K_M.gguf", "qwen_image_2.1_vae_bf16.safetensors"], (dir) => {
    const model = path.join(dir, MODEL);
    const args = buildModelArgs(model, dir);
    assert.equal(args[args.indexOf("--diffusion-model") + 1], model);
    assert.ok(args.includes("--llm") && args.includes("--vae") && args.includes("--lora-model-dir"));
    assert.ok(!args.includes("--model") && !args.includes("--llm_vision"));
    assert.equal(describeMissingComponents(model, dir), null);
  });
});

test("edited photos keep their shape", async () => {
  const { editSize } = await import(pathToFileURL(path.join(root, "app/frontend/src/utils/qwenImage.js")).href);
  assert.deepEqual(editSize(1000, 1000, 1024, 1024), { width: 1024, height: 1024 });
  const wide = editSize(1920, 1080, 1024, 1024);
  assert.ok(Math.abs(wide.width / wide.height - 16 / 9) < 0.06 && wide.width % 32 === 0 && wide.height % 32 === 0);
});

test("Qwen Image 2.1 files are recognised as image models", () => {
  assert.ok(require("../server/model-kind.cjs").IMAGE_ARCHITECTURES.has("qwen_image21"));
});

test("missing companion files are named", () => {
  withModels(["qwen_image_2.1_vae_bf16.safetensors"], (dir) => {
    assert.match(describeMissingComponents(path.join(dir, MODEL), dir), /Qwen3VL-8B-Instruct-Q4_K_M\.gguf/);
  });
});

test("Qwen requests use the speed LoRA and send photos as references", async () => {
  const originalFetch = global.fetch;
  const originalWindow = global.window;
  const calls = [];
  global.window = { location: { protocol: "http:" } };
  global.fetch = async (url, options) => {
    calls.push({ url, body: JSON.parse(options.body) });
    return { ok: true, status: 200, json: async () => ({ images: ["iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl2nWQAAAAASUVORK5CYII="] }) };
  };
  try {
    const { generateImage } = await import(`${pathToFileURL(path.join(root, "app/frontend/src/services/api.js")).href}?qwen-test`);
    const base = { width: 1216, height: 684, steps: 8, cfgScale: 1, seed: 1, sampler: "euler" };
    await generateImage("make it night", "", base, MODEL, "data:image/png;base64,QUJD");
    await generateImage("a cat", "", { ...base, cfgScale: 5, steps: 35 }, MODEL, null);
    assert.ok(calls[0].url.endsWith("/sdapi/v1/txt2img"));
    assert.deepEqual(calls[0].body.extra_images, ["QUJD"]);
    assert.equal(calls[0].body.lora.length, 1);
    assert.equal(calls[0].body.height % 32, 0);
    assert.equal(calls[1].body.lora, undefined);
    assert.equal(calls[1].body.extra_images, undefined);
  } finally {
    global.fetch = originalFetch;
    global.window = originalWindow;
  }
});

test("the image proxy only drops Origin for the app's own page", () => {
  const server = fs.readFileSync(path.join(root, "scripts/server/serve.cjs"), "utf8");
  const source = server.match(/function isSameOriginRequest\(req\) \{[\s\S]*?\n\}/)[0];
  const isSameOriginRequest = new Function(`${source}; return isSameOriginRequest;`)();
  const request = (origin) => ({ headers: { host: "localhost:1420", origin } });
  assert.equal(isSameOriginRequest(request("http://localhost:1420")), true);
  assert.equal(isSameOriginRequest(request("https://evil.example")), false);
  assert.equal(isSameOriginRequest(request("null")), false);
  assert.equal(isSameOriginRequest(request(undefined)), false);
});
