// Image models that ship as separate files (diffusion weights + text encoder + VAE) instead of
// one checkpoint. The diffusion file is what the user picks; its companions live in
// app/models/components/ so they never show up as models of their own.
const fs = require("fs");
const path = require("path");

const COMPONENTS_DIRNAME = "components";

const QWEN_IMAGE_21 = {
  id: "qwen-image-2.1",
  label: "Qwen Image 2.1",
  matches: (lower) => /qwen[-_. ]?image[-_. ]?2[._-]1/.test(lower) && /\.(gguf|safetensors)$/.test(lower),
  components: [
    { flag: "--llm", filename: "Qwen3VL-8B-Instruct-Q4_K_M.gguf", label: "text encoder", required: true },
    { flag: "--vae", filename: "qwen_image_2.1_vae_bf16.safetensors", label: "VAE", required: true },
    { flag: "--llm_vision", filename: "mmproj-Qwen3VL-8B-Instruct-Q8_0.gguf", label: "photo-editing add-on", required: false },
  ],
};

const FAMILIES = [QWEN_IMAGE_21];

function findMultiFileModel(modelPath) {
  const lower = path.basename(String(modelPath || "")).toLowerCase();
  return FAMILIES.find((family) => family.matches(lower)) || null;
}

function componentsDir(modelsDir) {
  return path.join(modelsDir, COMPONENTS_DIRNAME);
}

function missingComponents(family, modelsDir) {
  return family.components.filter((item) => item.required && !fs.existsSync(path.join(componentsDir(modelsDir), item.filename)));
}

// Launch arguments that replace "--model <file>" for a multi-file model
function buildModelArgs(modelPath, modelsDir) {
  const family = findMultiFileModel(modelPath);
  if (!family) return ["--model", modelPath];
  const dir = componentsDir(modelsDir);
  const args = ["--diffusion-model", modelPath, "--lora-model-dir", dir];
  for (const item of family.components) {
    const file = path.join(dir, item.filename);
    if (fs.existsSync(file)) args.push(item.flag, file);
  }
  return args;
}

function describeMissingComponents(modelPath, modelsDir) {
  const family = findMultiFileModel(modelPath);
  if (!family) return null;
  const missing = missingComponents(family, modelsDir);
  if (!missing.length) return null;
  return `${family.label} needs ${missing.map((item) => `its ${item.label} (${item.filename})`).join(" and ")}. Open Models > Library and download ${family.label} to get the missing files.`;
}

module.exports = { COMPONENTS_DIRNAME, findMultiFileModel, componentsDir, missingComponents, buildModelArgs, describeMissingComponents };
