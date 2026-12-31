const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { pathToFileURL } = require("node:url");

const root = path.resolve(__dirname, "..", "..");
const read = (relativePath) => fs.readFileSync(path.join(root, relativePath), "utf8");

test("text-to-image sends seed and sampling settings to sdapi", async () => {
  const api = read("app/frontend/src/services/api.js");
  assert.match(api, /\/sdapi\/v1\/txt2img/);
  assert.doesNotMatch(api, /\/v1\/images\/generations/);

  const calls = [];
  const originalFetch = global.fetch;
  const originalWindow = global.window;
  global.window = { location: { protocol: "http:" } };
  global.fetch = async (url, options) => {
    calls.push({ url, options });
    return {
      ok: true,
      status: 200,
      json: async () => ({
        images: ["iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl2nWQAAAAASUVORK5CYII="],
      }),
    };
  };

  try {
    const moduleUrl = `${pathToFileURL(path.join(root, "app/frontend/src/services/api.js")).href}?regression-test`;
    const { generateImage } = await import(moduleUrl);
    const result = await generateImage("a rocket", "", {
      width: 640,
      height: 384,
      steps: 17,
      cfgScale: 6.5,
      seed: 123456,
      sampler: "euler_a",
    }, "model.safetensors", null);

    assert.equal(calls.length, 1);
    assert.equal(calls[0].url, "/sdapi/v1/txt2img");
    const body = JSON.parse(calls[0].options.body);
    assert.deepEqual({
      width: body.width,
      height: body.height,
      steps: body.steps,
      cfg_scale: body.cfg_scale,
      seed: body.seed,
      sampler_name: body.sampler_name,
    }, {
      width: 640,
      height: 384,
      steps: 17,
      cfg_scale: 6.5,
      seed: 123456,
      sampler_name: "euler_a",
    });
    assert.equal(result.seed, 123456);
  } finally {
    global.fetch = originalFetch;
    global.window = originalWindow;
  }
});

test("web search preserves percent encoding in DuckDuckGo destination URLs", async (t) => {
  const { EventEmitter } = require("node:events");
  const { Readable } = require("node:stream");
  const { webSearch } = require("../search/providers");
  const urls = [
    "https://example.com/path%2Fsegment?q=a%26b&literal=%2520",
    "https://example.com/discount?value=50%25",
    "https://example.com/caf%C3%A9?q=%E4%B8%AD%E6%96%87",
    "https://example.com/plain?q=hello+world",
  ];
  const html = urls.map((url, index) => {
    const params = new URLSearchParams({ uddg: url, rut: "tracking" });
    const href = `//duckduckgo.com/l/?${params}`.replaceAll("&", "&amp;");
    return `<a class="result__a" href="${href}">Result ${index}</a>`;
  }).join("\n");
  t.mock.method(require("node:https"), "get", (_url, _options, callback) => {
    const response = Readable.from([html]);
    response.statusCode = 200;
    callback(response);
    return new EventEmitter();
  });
  const results = await webSearch("test query");
  assert.deepEqual(results.map((result) => result.url), urls);
});

test("chat streams propagate backend and consumer errors", async (t) => {
  const { streamChatWithLlm } = await import(pathToFileURL(path.join(root, "app/frontend/src/services/api.js")).href);
  const delta = { choices: [{ delta: { content: "Partial answer" } }] };
  for (const scenario of [
    { name: "error before content", events: [{ error: { message: "Context size exceeded" } }], error: "Context size exceeded" },
    { name: "error after partial content", events: [delta, { error: { message: "Backend ran out of memory" } }], error: "Backend ran out of memory" },
    { name: "string error", events: [delta, { error: "Backend stopped" }], error: "Backend stopped" },
    { name: "consumer error", events: [delta], error: "Rendering failed", onToken() { throw new Error("Rendering failed"); } },
  ]) {
    await t.test(scenario.name, async (t) => {
      const body = new ReadableStream({
        start(controller) {
          const events = scenario.events.map((event) => `data: ${JSON.stringify(event)}\n\n`).join("");
          controller.enqueue(new TextEncoder().encode(events + "data: [DONE]\n\n"));
          controller.close();
        },
      });
      t.mock.method(global, "fetch", async () => new Response(body));
      await assert.rejects(streamChatWithLlm([], {}, scenario.onToken || (() => {})), { message: scenario.error });
      assert.equal(body.locked, false);
    });
  }
});

test("chat streams preserve fragmented content, reasoning, sources and metadata", async (t) => {
  const { streamChatWithLlm } = await import(pathToFileURL(path.join(root, "app/frontend/src/services/api.js")).href);
  const sources = [{ title: "Example", url: "https://example.com/" }];
  const usage = { completion_tokens: 1 };
  const timings = { predicted_ms: 10 };
  const events = [
    `event: web_sources\r\ndata: ${JSON.stringify({ sources })}\r\n\r\n`,
    `data: ${JSON.stringify({ choices: [{ delta: { reasoning_content: "Thinking" } }] })}\n\n`,
    `data: ${JSON.stringify({ choices: [{ delta: { content: "Caf\u00e9" }, finish_reason: "stop" }], usage, timings })}\n\n`,
    "data: [DONE]\n\n",
  ];
  const bytes = new TextEncoder().encode(events.join(""));
  const body = new ReadableStream({
    start(controller) {
      for (const byte of bytes) controller.enqueue(Uint8Array.of(byte));
      controller.close();
    },
  });
  t.mock.method(global, "fetch", async () => new Response(body));
  const updates = [];
  const result = await streamChatWithLlm([], {}, (...args) => updates.push(args));
  assert.deepEqual(result, { content: "Caf\u00e9", reasoningContent: "Thinking", webSources: sources, usage, timings, finishReason: "stop" });
  assert.equal(updates.length, 2);
  assert.equal(body.locked, false);
});

test("slow image generation has no fixed proxy timeout and blocks destructive restarts", () => {
  const server = read("scripts/server/serve.cjs");
  assert.match(server, /function proxyImageBackendRequest[\s\S]*?timeout:\s*0/);
  assert.match(server, /if \(generationState\.active\)[\s\S]*?Image generation is in progress/);
});

test("Windows OpenVINO setup only accepts Intel NPUs and remains optional", () => {
  const setup = read("scripts/setup/setup.ps1");
  const openvino = read("scripts/setup/setup-openvino-npu.ps1");
  assert.match(setup, /function Get-IntelOpenVinoNpu/);
  assert.match(setup, /Intel.*AI Boost\|NPU/);
  assert.match(setup, /Continuing with the available GPU\/CPU backends/);
  assert.match(openvino, /Intel.*AI Boost\|NPU/);
  assert.doesNotMatch(setup, /\$_.Name -match "NPU"/);
  assert.doesNotMatch(openvino, /\$_.Name -match "NPU"/);
});

test("macOS launch and setup detect Apple Silicon even under Rosetta", () => {
  for (const relativePath of [
    "mac.sh",
    "scripts/setup/setup.sh",
    "scripts/setup/setup-llama.sh",
    "scripts/setup/setup-whisper.sh",
    "scripts/setup/setup-coreml-npu.sh",
  ]) {
    assert.match(read(relativePath), /hw\.optional\.arm64/, relativePath);
  }
  assert.match(read("scripts/setup/setup.sh"), /INSTALLED_NODE_ARCH/);
});

test("Linux setup detects required libraries and rejects mixed ROCm Vulkan files", () => {
  const setup = read("scripts/setup/setup.sh");
  assert.match(setup, /libgomp\.so\.1/);
  assert.match(setup, /libvulkan\.so\.1/);
  assert.match(setup, /hipblas\|rocblas\|amdhip/);
  assert.match(setup, /rm -rf "\$dir"\n  mv "\$staging" "\$dir"/);
});

test("Windows launcher remains ASCII-safe for cmd.exe", () => {
  const launcher = fs.readFileSync(path.join(root, "windows.bat"));
  assert.equal([...launcher].some((byte) => byte > 0x7f), false);
});

test("Windows Vulkan setup repairs issue 10 runtime and RX 580 backend failures", () => {
  const setup = read("scripts/setup/setup.ps1");
  const server = read("scripts/server/serve.cjs");

  assert.match(setup, /https:\/\/aka\.ms\/vc14\/vc_redist\.x64\.exe/);
  assert.match(setup, /VCOMP140\.dll/);
  assert.match(setup, /sd-master-400a530-bin-win-vulkan-x64\.zip/);
  assert.match(setup, /\.backend-version/);

  assert.match(server, /backendName === "vulkan"[\s\S]*?getPreferredVulkanBackendName\(\)/);
  assert.match(server, /0xC0000135/);
  assert.match(server, /Microsoft Visual C\+\+ runtime/);
});

test("Windows setup repairs issue 44 illegal instructions and RTX 50 CUDA runtime", () => {
  const setup = read("scripts/setup/setup.ps1");
  const server = read("scripts/server/serve.cjs");

  assert.match(setup, /sd-master-400a530-bin-win-cuda12-x64\.zip/);
  assert.match(setup, /cudart-sd-bin-win-cu12-x64\.zip/);
  assert.match(setup, /sd-master-400a530-bin-win-cpu-x64\.zip/);
  assert.doesNotMatch(setup, /cudart-llama-bin-win-cuda-12\.4-x64/);

  assert.match(server, /3221225501/);
  assert.match(server, /0xC000001D: illegal CPU instruction/);
  assert.match(server, /runtime-dispatched Windows backend/);
});

test("Kokoro setup uses pinned online dependencies and skips optional CUDA payloads", () => {
  for (const relativePath of ["scripts/setup/setup-tts.ps1", "scripts/setup/setup-tts.sh"]) {
    const setup = read(relativePath);
    assert.match(setup, /ONNXRUNTIME_NODE_INSTALL_CUDA/);
    assert.match(setup, /prefer-online/);
    assert.match(setup, /\bci\b/);
    assert.doesNotMatch(setup, /prefer-offline/);
  }
});

test("issue 101: Kokoro setup declares build dependencies for sharp compilation", () => {
  for (const relativePath of ["scripts/setup/setup-tts.ps1", "scripts/setup/setup-tts.sh"]) {
    const setup = read(relativePath);
    assert.match(setup, /node-addon-api/);
    assert.match(setup, /node-gyp/);
  }
});

test("model imports retry locked files and explain large-drive failures", () => {
  const server = read("scripts/server/serve.cjs");
  assert.match(server, /function withFileRetrySync/);
  assert.match(server, /function replaceFileWithRetry/);
  assert.match(server, /fs\.openSync\(tempPath, "w"\)/);
  assert.match(server, /FAT32 files are limited to 4 GB/);
  assert.match(server, /ensureStorageCapacity\(targetDir/);
});

test("CoreML setup installs and validates PyTorch", () => {
  const setup = read("scripts/setup/setup-coreml-npu.sh");
  assert.match(setup, /pip install torch/);
  assert.match(setup, /import torch/);
});

test("image generator exposes the wired negative prompt", () => {
  const generator = read("app/frontend/src/components/Generator.jsx");
  assert.match(generator, />Negative prompt</);
  assert.match(generator, /value=\{negativePrompt\}/);
  assert.match(generator, /setNegativePrompt\(e\.target\.value\)/);
});

test("text chat accepts document attachments without requiring a vision model", () => {
  const chat = read("app/frontend/src/components/TextChat.jsx");
  assert.match(chat, /disabled=\{!status\.ready \|\| isBusy\}/);
  assert.match(chat, /type: "document"/);
  assert.match(chat, /if \(!supportsVision\)[\s\S]*?Vision Model Required/);
});

test("issue 90: llama.cpp backend updates on release bumps and mllama fails with a clear message", () => {
  const ps1 = read("scripts/setup/setup-llama.ps1");
  const sh = read("scripts/setup/setup-llama.sh");
  const server = read("scripts/server/serve.cjs");

  assert.match(ps1, /\.llama-release/);
  assert.match(sh, /\.llama-release/);
  assert.match(server, /readGgufArchitecture/);
  assert.match(server, /mllama/);
  assert.match(server, /describeLlmProbeFailure/);
  assert.match(server, /failures\.length === 0 \? \{ preferredBackend/);
});

test("issue 84: in-app CUDA image backend download also installs the CUDA runtime", () => {
  const server = read("scripts/server/serve.cjs");
  assert.match(server, /runtimeUrl: `\$\{IMAGE_ENGINE_URL\}\/cudart-sd-bin-win-cu12-x64\.zip`/);
  assert.match(server, /startImageBackendDownload\(backend\.id, 0, "", "runtime"\)/);
});

test("issue 96: model downloads reject repository pages and HTML responses", () => {
  const server = read("scripts/server/serve.cjs");
  assert.match(server, /function getModelDownloadUrlIssue/);
  assert.match(server, /Hugging Face repository page, not a model file/);
  assert.match(server, /content-type"\] \|\| ""\)\.toLowerCase\(\)\.includes\("text\/html"\)/);
});

test("issue 85: chat shows reasoning, scrolls only the message list, renders tables, math and PDFs", () => {
  const chat = read("app/frontend/src/components/TextChat.jsx");
  assert.doesNotMatch(chat, /<ThinkingBlock/);
  assert.match(chat, /<ChatThinkingSection/);
  assert.match(chat, /"<think>"/);
  assert.doesNotMatch(chat, /\.scrollIntoView\(/);
  assert.match(chat, /type: "table"/);
  assert.match(chat, /katex\.renderToString/);
  assert.match(chat, /extractPdfText/);
  const server = read("scripts/server/serve.cjs");
  assert.match(server, /async function planWebSearchQuery/);
});

test("issue 105: chat renders syntax-highlighted code blocks with copy support", () => {
  const chat = read("app/frontend/src/components/TextChat.jsx");
  const pkg = JSON.parse(read("app/frontend/package.json"));
  assert.ok(pkg.dependencies.prismjs, "prismjs must be in frontend dependencies");
  assert.match(chat, /import Prism from "prismjs"/);
  assert.match(chat, /prism-tomorrow\.css/);
  assert.match(chat, /Prism\.highlight/);
  assert.match(chat, /markdown-code-copy-btn/);
  assert.match(chat, /markdown-code-wrapper/);
});

test("issue 82: speech upload converts any browser-decodable audio to 16 kHz WAV", () => {
  const speech = read("app/frontend/src/components/SpeechTranscriber.jsx");
  assert.match(speech, /convertAudioFileTo16kWav/);
  assert.doesNotMatch(speech, /V1 accepts WAV files only/);
  assert.match(read("scripts/server/serve.cjs"), /readBinaryBody\(req, limitBytes = 1024 \* 1024 \* 1024\)/);
});

test("issue 87: vision catalog models ship matching projectors and never borrow another model's", () => {
  const manager = read("app/frontend/src/components/ModelManager.jsx");
  assert.match(manager, /mmproj-Qwen2\.5-VL-3B-Instruct-Q8_0\.gguf/);
  assert.match(manager, /mmproj-Qwen2\.5-VL-7B-Instruct-Q8_0\.gguf/);
  const server = read("scripts/server/serve.cjs");
  assert.match(server, /lower\.includes\("qwen2\.5-vl"\)/);
  assert.doesNotMatch(server, /lower === "mmproj-model-f16\.gguf" \|\| lower\.includes\("mmproj"\)/);
});

test("issue 86: image backend validation keeps the real failure reason", () => {
  const server = read("scripts/server/serve.cjs");
  assert.match(server, /amdgpu\.si_support=1/);
  assert.match(server, /build_from_source\.sh/);
  assert.doesNotMatch(server, /In-app backend downloads are currently available for Windows image backends\./);
});

test("launchers update a stale llama.cpp backend so existing installs get backend fixes", () => {
  assert.match(read("mac.sh"), /scripts\/setup\/update-llama\.sh/);
  assert.match(read("linux.sh"), /scripts\/setup\/update-llama\.sh/);
  assert.match(read("windows.bat"), /scripts\\setup\\update-llama\.ps1/);
  const sh = read("scripts/setup/update-llama.sh");
  assert.match(sh, /\.llama-release/);
  assert.match(sh, /setup-llama\.sh/);
  const ps1 = read("scripts/setup/update-llama.ps1");
  assert.match(ps1, /\.llama-release/);
  assert.match(ps1, /setup-llama\.ps1/);
  // The release the updater compares against must be the one setup-llama actually installs.
  assert.match(read("scripts/setup/setup-llama.sh"), /^RELEASE="\$\{LLAMA_RELEASE:-b\d+\}"$/m);
  assert.match(read("scripts/setup/setup-llama.ps1"), /param\(\[string\]\$Release = "b\d+"\)/);
});

test("every install path uses the same image engine release", () => {
  const release = read("scripts/setup/setup.sh").match(/^SD_RELEASE="([^"]+)"$/m)[1];
  const hash = release.split("-").pop();
  const windowsSetup = read("scripts/setup/setup.ps1");
  assert.match(windowsSetup, new RegExp(`^\\$imageEngineRelease = "${release}"`, "m"));
  for (const file of ["scripts/setup/setup.ps1", "scripts/server/serve.cjs"]) {
    const source = read(file);
    const urls = source.match(/stable-diffusion\.cpp\/releases\/download\/[\w.-]+/g);
    assert.ok(urls.length > 0 && urls.every((url) => url.endsWith(release)), file);
    const archives = source.match(/sd-master-[0-9a-f]+-bin-win-/g);
    assert.ok(archives.length >= 3 && archives.every((name) => name.includes(hash)), file);
  }
  assert.match(read("scripts/server/serve.cjs"), new RegExp(`IMAGE_ENGINE_RELEASE = "${release}"`));
  assert.match(read("scripts/build/build_from_source.sh"), new RegExp(`PINNED_TAG="${release}"`));
});

test("Windows and Linux launchers update an outdated image engine", () => {
  assert.match(read("linux.sh"), /scripts\/setup\/update-image\.sh/);
  assert.match(read("windows.bat"), /scripts\\setup\\update-image\.ps1/);
  assert.match(read("scripts/setup/update-image.sh"), /--image-engine-only/);
  assert.match(read("scripts/setup/update-image.ps1"), /-ImageEngineOnly/);
});

test("Linux setup copies versioned engine libraries", () => {
  assert.match(read("scripts/setup/setup.sh"), /-name "\*\.so\.\[0-9\]"/);
});
