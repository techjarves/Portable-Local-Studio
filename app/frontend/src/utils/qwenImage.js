// Qwen Image 2.1 differs from the single-file SD models: it is loaded from several files, runs in
// 8 steps through a speed LoRA, and edits a photo by reading it as a reference image.
const QWEN_IMAGE_21 = /qwen[-_. ]?image[-_. ]?2[._-]1/i;

export const QWEN_SPEED_LORA = "chatrlabs-omni-turbo-v0.2-8step-fp32.safetensors";

export const QWEN_DEFAULTS = { steps: 8, standardSteps: 8, cfgScale: 1.0, sampler: "er_sde", width: 1024, height: 1024 };

export const isQwenImage21 = (modelName) => QWEN_IMAGE_21.test(String(modelName || "").split(/[\\/]/).pop());

// The engine needs sizes divisible by 32
export const alignTo32 = (value) => Math.max(256, Math.round((Number(value) || 1024) / 32) * 32);

// The speed LoRA is trained for CFG 1; with higher CFG the model runs its slower standard mode
export const usesSpeedLora = (cfgScale) => Number(cfgScale) <= 1.05;

// Size for an edited photo: the photo's own shape at about the same pixel count as the chosen size
export const editSize = (photoWidth, photoHeight, width, height) => {
  const ratio = Math.min(4, Math.max(0.25, photoWidth / photoHeight));
  const pixels = (Number(width) || 1024) * (Number(height) || 1024);
  return { width: alignTo32(Math.sqrt(pixels * ratio)), height: alignTo32(Math.sqrt(pixels / ratio)) };
};

export const readImageSize = (dataUrl) => new Promise((resolve) => {
  if (typeof Image === "undefined") return resolve(null);
  const image = new Image();
  image.onload = () => resolve({ width: image.naturalWidth, height: image.naturalHeight });
  image.onerror = () => resolve(null);
  image.src = dataUrl;
});
