#!/usr/bin/env python3
import argparse
import base64
import json
import re
import os
import shutil
import subprocess
import sys
import tempfile
import time
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import numpy as np
import torch
from python_coreml_stable_diffusion.pipeline import (
    StableDiffusionPipeline,
    StableDiffusionXLPipeline,
    get_coreml_pipe,
    SCHEDULER_MAP
)



# runwayml/stable-diffusion-v1-5 was removed from Hugging Face in 2024; this is its official mirror.
SD15_REPO = "stable-diffusion-v1-5/stable-diffusion-v1-5"

MODEL_VERSION_BY_NAME = {
    "coreml-stable-diffusion-v1-5": SD15_REPO,
    "stable-diffusion-v1-5": SD15_REPO,
    "stable-diffusion-v1-4": "CompVis/stable-diffusion-v1-4",
    "cyberrealistic": SD15_REPO,
}

# The scheduler every SD 1.x checkpoint ships with (scheduler/scheduler_config.json in the SD 1.5 repo)
SD15_SCHEDULER_CONFIG = {
    "num_train_timesteps": 1000,
    "beta_start": 0.00085,
    "beta_end": 0.012,
    "beta_schedule": "scaled_linear",
    "skip_prk_steps": True,
    "set_alpha_to_one": False,
    "steps_offset": 1,
    "clip_sample": False,
    "prediction_type": "epsilon",
}


def build_offline_reference_pipe(resource_dir: Path):
    """Build what get_coreml_pipe needs (tokenizer + scheduler) from the files inside the model
    folder, so SD 1.x CoreML models load fully offline with no multi-GB PyTorch download.
    Returns None when the folder has no tokenizer files."""
    vocab = resource_dir / "vocab.json"
    merges = resource_dir / "merges.txt"
    if not (vocab.is_file() and merges.is_file()):
        return None
    from types import SimpleNamespace
    from transformers import CLIPTokenizer
    from diffusers import DPMSolverMultistepScheduler

    tokenizer = CLIPTokenizer(
        vocab_file=str(vocab),
        merges_file=str(merges),
        bos_token="<|startoftext|>",
        eos_token="<|endoftext|>",
        unk_token="<|endoftext|>",
        pad_token="<|endoftext|>",
        model_max_length=77,
    )
    # DPM++ by default: SD 1.5's stock PNDM over-saturates CoreML output at the usual 20 steps.
    # Requests that name a sampler still switch scheduler per image.
    scheduler = DPMSolverMultistepScheduler.from_config(SD15_SCHEDULER_CONFIG)
    # No PyTorch feature extractor offline, so the Core ML safety checker is skipped too
    return SimpleNamespace(tokenizer=tokenizer, scheduler=scheduler, feature_extractor=None, safety_checker=None)


def get_scheduler_class(name: str):
    name = str(name).lower().replace(" ", "").replace("_", "").replace("-", "")
    if "eulerancestral" in name or "eulera" in name:
        return SCHEDULER_MAP.get("EulerAncestralDiscrete")
    if "euler" in name:
        return SCHEDULER_MAP.get("EulerDiscrete")
    if "dpm" in name:
        return SCHEDULER_MAP.get("DPMSolverMultistep")
    if "ddim" in name:
        return SCHEDULER_MAP.get("DDIM")
    if "lms" in name:
        return SCHEDULER_MAP.get("LMSDiscrete")
    if "pndm" in name:
        return SCHEDULER_MAP.get("PNDM")
    return None



def json_response(handler, code, payload):
    body = json.dumps(payload).encode("utf-8")
    handler.send_response(code)
    handler.send_header("Content-Type", "application/json")
    handler.send_header("Access-Control-Allow-Origin", "*")
    handler.send_header("Content-Length", str(len(body)))
    handler.end_headers()
    handler.wfile.write(body)


def find_coreml_resource_dir(model_path: Path) -> Path:
    candidates = [
        model_path,
        model_path / "Resources",
        model_path / "compiled",
        model_path / "packages",
        model_path / "split_einsum_v2" / "compiled",
        model_path / "split_einsum" / "compiled",
        model_path / "original" / "compiled",
        model_path / "split_einsum_v2" / "packages",
        model_path / "split_einsum" / "packages",
        model_path / "original" / "packages",
    ]

    required_names = {
        "text_encoder.mlmodelc",
        "text_encoder.mlpackage",
        "textencoder.mlmodelc",
        "textencoder.mlpackage",
    }
    for candidate in candidates:
        if not candidate.is_dir():
            continue
        names = {entry.name.lower() for entry in candidate.iterdir()}
        has_text_encoder = bool(names & required_names)
        has_unet = "unet.mlmodelc" in names or "unet.mlpackage" in names
        if has_text_encoder and has_unet:
            return candidate

    for candidate in model_path.rglob("*"):
        if not candidate.is_dir():
            continue
        names = {entry.name.lower() for entry in candidate.iterdir()}
        has_text_encoder = bool(names & required_names)
        has_unet = "unet.mlmodelc" in names or "unet.mlpackage" in names
        if has_text_encoder and has_unet:
            return candidate

    raise FileNotFoundError(
        f"Could not find CoreML resources under {model_path}. "
        "Expected a folder containing text_encoder and unet .mlmodelc/.mlpackage files."
    )


def infer_model_version(model_path: Path) -> str:
    override = os.environ.get("COREML_MODEL_VERSION")
    if override:
        return override
    lower = model_path.name.lower()
    for needle, version in MODEL_VERSION_BY_NAME.items():
        if needle in lower:
            return version
    return SD15_REPO


def infer_model_sources(resource_dir: Path) -> str:
    names = {entry.name.lower() for entry in resource_dir.iterdir()}
    if any(name.endswith(".mlmodelc") for name in names):
        return "compiled"
    return "packages"


def has_coreml_safety_checker(resource_dir: Path, sources: str, model_version: str) -> bool:
    names = {entry.name.lower() for entry in resource_dir.iterdir()}
    if sources == "compiled":
        return "safetychecker.mlmodelc" in names
    package_name = f"Stable_Diffusion_version_{model_version}_safety_checker.mlpackage".replace("/", "_").lower()
    return package_name in names


def latest_png(root: Path) -> Path:
    images = sorted(root.rglob("*.png"), key=lambda p: p.stat().st_mtime, reverse=True)
    if not images:
        raise FileNotFoundError("CoreML generation finished but did not write a PNG output.")
    return images[0]


def load_vae_encoder(resources: Path, sources: str, compute_unit: str):
    """The optional VAEEncoder next to the other Core ML models; it is what makes image-to-image
    possible. Returns None when the model folder does not include one."""
    from python_coreml_stable_diffusion.coreml_model import CoreMLModel
    names = (["VAEEncoder.mlmodelc", "vae_encoder.mlmodelc"] if sources == "compiled"
             else ["VAEEncoder.mlpackage", "vae_encoder.mlpackage"])
    for name in names:
        candidate = resources / name
        if candidate.exists():
            try:
                print(f"[coreml-npu] Loading VAE encoder for image-to-image: {candidate.name}", flush=True)
                return CoreMLModel(str(candidate), compute_unit, sources=sources)
            except Exception as exc:
                print(f"[coreml-npu] VAE encoder could not be loaded, image-to-image disabled: {exc}", flush=True)
                return None
    print("[coreml-npu] No VAEEncoder in this model folder; image-to-image is not available for it.", flush=True)
    return None


def prepare_init_image(data_b64: str, width: int, height: int):
    """Base64 image -> float16 array shaped (1, 3, height, width) in [-1, 1], center-cropped to fit."""
    import io
    from PIL import Image, ImageOps
    raw = base64.b64decode(re.sub(r"^data:[^;]+;base64,", "", data_b64))
    image = Image.open(io.BytesIO(raw))
    image = ImageOps.exif_transpose(image).convert("RGB")
    image = ImageOps.fit(image, (width, height), method=Image.LANCZOS)
    array = np.asarray(image).astype(np.float32) / 127.5 - 1.0
    return np.transpose(array, (2, 0, 1))[None].astype(np.float16)


def generate_img2img(pipe, encoder, init_image_b64, prompt, negative_prompt, steps, guidance, strength):
    """Image-to-image for the Core ML pipeline, which only ships text-to-image: encode the picture,
    add noise for the chosen strength, then run the normal denoising loop from that point."""
    import torch
    strength = min(max(float(strength), 0.05), 1.0)
    do_cfg = guidance > 1.0

    text_embeddings, _ = pipe._encode_prompt(
        prompt=prompt, prompt_2=None, do_classifier_free_guidance=do_cfg,
        negative_prompt=negative_prompt, negative_prompt_2=None,
    )

    pixels = prepare_init_image(init_image_b64, pipe.width, pipe.height)
    encoded = np.array(encoder(z=pixels)["latent"], dtype=np.float32)
    if encoded.shape[1] == 8:      # mean + logvar: use the mean
        encoded = encoded[:, :4]
    init_latents = encoded * 0.18215

    pipe.scheduler.set_timesteps(steps)
    init_steps = max(1, min(int(steps * strength), steps))
    timesteps = pipe.scheduler.timesteps[steps - init_steps:]
    noise = np.random.randn(*init_latents.shape).astype(np.float32)
    latents = pipe.scheduler.add_noise(
        torch.from_numpy(init_latents), torch.from_numpy(noise), timesteps[:1]
    ).numpy()

    extra_step_kwargs = pipe.prepare_extra_step_kwargs(0.0)
    for t in timesteps:
        model_input = np.concatenate([latents] * 2) if do_cfg else latents
        model_input = pipe.scheduler.scale_model_input(model_input, t)
        if isinstance(model_input, torch.Tensor):
            model_input = model_input.numpy()
        timestep = np.array([t, t] if do_cfg else [t], np.float16)
        noise_pred = pipe.unet(
            sample=model_input.astype(np.float16),
            timestep=timestep,
            encoder_hidden_states=text_embeddings.astype(np.float16),
        )["noise_pred"]
        if do_cfg:
            uncond, cond = np.split(noise_pred, 2)
            noise_pred = uncond + guidance * (cond - uncond)
        latents = pipe.scheduler.step(
            torch.from_numpy(noise_pred), t, torch.from_numpy(latents), **extra_step_kwargs
        ).prev_sample.numpy()

    return pipe.numpy_to_pil(pipe.decode_latents(latents))[0]


class CoreMLServerState:
    def __init__(self, model: Path, steps: int, cfg_scale: float):
        self.model = model
        self.resources = find_coreml_resource_dir(model)
        self.model_version = infer_model_version(model)
        self.steps = steps
        self.cfg_scale = cfg_scale
        self.started_at = time.time()
        self.lock = threading.Lock()

        compute_unit = os.environ.get("COREML_COMPUTE_UNIT", "CPU_AND_NE")
        sources = infer_model_sources(self.resources)

        # Load CoreML pipeline components on startup: offline from the model folder when possible
        pytorch_pipe = None
        if 'xl' not in self.model_version:
            pytorch_pipe = build_offline_reference_pipe(self.resources)
        if pytorch_pipe is not None:
            print("[coreml-npu] Using the tokenizer bundled with the model (offline, no download).", flush=True)
        else:
            print(f"[coreml-npu] Loading PyTorch reference configuration for model version: {self.model_version}", flush=True)
            SDP = StableDiffusionXLPipeline if 'xl' in self.model_version else StableDiffusionPipeline
            pytorch_pipe = SDP.from_pretrained(self.model_version)

        if pytorch_pipe.safety_checker is not None and not has_coreml_safety_checker(self.resources, sources, self.model_version):
            print("[coreml-npu] Safety checker Core ML model not found; running without safety checker.", flush=True)
            pytorch_pipe.safety_checker = None

        print(f"[coreml-npu] Loading Core ML models from: {self.resources} (compute unit: {compute_unit}, sources: {sources})", flush=True)
        self.pipe = get_coreml_pipe(
            pytorch_pipe=pytorch_pipe,
            mlpackages_dir=self.resources,
            model_version=self.model_version,
            compute_unit=compute_unit,
            sources=sources
        )
        self.vae_encoder = load_vae_encoder(self.resources, sources, compute_unit)
        print("[coreml-npu] Core ML models loaded successfully.", flush=True)



def make_handler(state: CoreMLServerState):
    class Handler(BaseHTTPRequestHandler):
        def do_OPTIONS(self):
            self.send_response(204)
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Access-Control-Allow-Headers", "Content-Type")
            self.send_header("Access-Control-Allow-Methods", "GET,POST,OPTIONS")
            self.end_headers()

        def do_GET(self):
            if self.path == "/health":
                json_response(self, 200, {
                    "ok": True,
                    "ready": True,
                    "model": str(state.model),
                    "resources": str(state.resources),
                    "model_version": state.model_version,
                    "img2img": state.vae_encoder is not None,
                    "uptime_sec": round(time.time() - state.started_at, 1),
                })
                return
            if self.path == "/v1/models":
                json_response(self, 200, {
                    "object": "list",
                    "data": [{
                        "id": state.model.name,
                        "object": "model",
                        "owned_by": "local-coreml",
                    }],
                })
                return
            json_response(self, 404, {"ok": False, "error": "Unknown endpoint"})

        def do_POST(self):
            if self.path.split("?")[0] not in ("/v1/images/generations", "/sdapi/v1/txt2img", "/sdapi/v1/img2img"):
                json_response(self, 404, {"ok": False, "error": "Unknown endpoint"})
                return

            try:
                if not hasattr(state, "pipe") or not state.pipe:
                    raise RuntimeError("CoreML pipeline is not initialized or failed to load.")

                length = int(self.headers.get("Content-Length", "0") or "0")
                payload = json.loads(self.rfile.read(length).decode("utf-8") or "{}")
                prompt = str(payload.get("prompt") or "").strip()
                if not prompt:
                    raise ValueError("Prompt is required")

                size = str(payload.get("size") or "512x512").lower().split("x")
                if len(size) == 2 and size != ["512", "512"]:
                    raise ValueError("CoreML models in this app currently generate at their compiled resolution, normally 512x512.")

                steps = max(1, int(payload.get("steps") or state.steps or 30))
                guidance = float(payload.get("cfg_scale") or state.cfg_scale or 7.0)
                if guidance <= 1.0:
                    print("[coreml-npu] CFG scale <= 1 can disable classifier-free guidance, but this compiled UNet expects CFG batch shape. Using cfg_scale=7.0.", flush=True)
                    guidance = 7.0
                seed = int(payload.get("seed")) if payload.get("seed") not in (None, -1) else int(time.time_ns() % (2 ** 32))
                negative_prompt = str(payload.get("negative_prompt") or "").strip()

                started = time.time()

                # Dynamic sampler / scheduler swap
                sampler = payload.get("sample_method") or payload.get("sampler") or payload.get("sampler_name")
                if sampler and hasattr(state, "pipe") and state.pipe:
                    scheduler_cls = get_scheduler_class(sampler)
                    if scheduler_cls is not None and state.pipe.scheduler.__class__ != scheduler_cls:
                        print(f"[coreml-npu] Switching scheduler to {scheduler_cls.__name__}", flush=True)
                        state.pipe.scheduler = scheduler_cls.from_config(state.pipe.scheduler.config)

                print("[coreml-npu] generating image", flush=True)
                np.random.seed(seed)

                # Thread safe execution of the in-memory pipeline
                init_image = payload.get("image") or (payload.get("init_images") or [None])[0]
                with state.lock:
                    if init_image:
                        if state.vae_encoder is None:
                            raise ValueError("This Core ML model has no VAEEncoder, so image-to-image is not available. Use a model folder that includes VAEEncoder.mlmodelc.")
                        strength = payload.get("denoising_strength") or payload.get("strength") or 0.7
                        print(f"[coreml-npu] image-to-image, strength {strength}", flush=True)
                        image = generate_img2img(
                            state.pipe, state.vae_encoder, init_image, prompt,
                            negative_prompt if negative_prompt else None, steps, guidance, strength,
                        )
                    else:
                        output = state.pipe(
                            prompt=prompt,
                            height=state.pipe.height,
                            width=state.pipe.width,
                            num_inference_steps=steps,
                            guidance_scale=guidance,
                            negative_prompt=negative_prompt if negative_prompt else None,
                        )
                        image = output.images[0]

                # Convert to base64 PNG
                import io
                buffered = io.BytesIO()
                image.save(buffered, format="PNG")
                encoded = base64.b64encode(buffered.getvalue()).decode("ascii")

                print("[coreml-npu] decoding complete", flush=True)
                json_response(self, 200, {
                    "created": int(time.time()),
                    "data": [{
                        "b64_json": encoded,
                        "seed": seed,
                    }],
                    "duration_sec": round(time.time() - started, 2),
                })
            except Exception as exc:
                import traceback
                traceback.print_exc()
                json_response(self, 500, {"ok": False, "error": str(exc)})


        def log_message(self, fmt, *args):
            print("[coreml-npu-http] " + fmt % args, flush=True)

    return Handler


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--listen-port", required=True, type=int)
    parser.add_argument("--model", required=True, type=Path)
    parser.add_argument("--steps", type=int, default=30)
    parser.add_argument("--cfg-scale", type=float, default=7.0)
    args = parser.parse_args()

    state = CoreMLServerState(args.model, args.steps, args.cfg_scale)
    print(f"[coreml-npu] Model: {state.model}", flush=True)
    print(f"[coreml-npu] Resources: {state.resources}", flush=True)
    print(f"[coreml-npu] Model version: {state.model_version}", flush=True)
    print("| 1/1 - CoreML resources ready", flush=True)
    server = ThreadingHTTPServer(("127.0.0.1", args.listen_port), make_handler(state))
    print(f"[coreml-npu] listening on http://127.0.0.1:{args.listen_port}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
