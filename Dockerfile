# GPU worker image: everything that used to be installed from PyPI on every rented machine.
# Open-source packages only. No model weights, no tokens, no project content.
FROM pytorch/pytorch:2.15.0-cuda13.2-cudnn9-runtime
ENV DEBIAN_FRONTEND=noninteractive PIP_ROOT_USER_ACTION=ignore PIP_BREAK_SYSTEM_PACKAGES=1 \
    UV_LINK_MODE=hardlink HF_HOME=/workspace/hf HF_HUB_DISABLE_TELEMETRY=1
RUN apt-get update -qq && apt-get install -y -qq --no-install-recommends \
      git rsync curl perl ffmpeg sox libsndfile1 ca-certificates && rm -rf /var/lib/apt/lists/*
RUN pip install -q uv==0.12.5

# Image generation: ComfyUI at the commit the project uses
ARG COMFY_COMMIT=892d255e7ad412fb318edad0a06b4e7b667f9ccc
RUN git clone -q https://github.com/comfyanonymous/ComfyUI.git /workspace/ComfyUI \
 && cd /workspace/ComfyUI && git checkout -q $COMFY_COMMIT && pip install -q -r requirements.txt

# Voice: text-to-speech and speech recognition environments, from their lock files, at the paths the scripts use
COPY voice/tts /workspace/yt/tools/tts/qwen3-tts
COPY voice/asr /workspace/yt/tools/stt/qwen3-asr
RUN cd /workspace/yt \
 && uv sync -q --frozen --project tools/tts/qwen3-tts \
 && uv sync -q --frozen --project tools/stt/qwen3-asr \
 && rm -rf /root/.cache/uv

# Vision for parallax layers: depth and matting
RUN uv venv -q /opt/vision --system-site-packages \
 && uv pip install -q --python /opt/vision/bin/python \
      "git+https://github.com/ByteDance-Seed/Depth-Anything-3" transformers timm kornia einops addict opencv-python-headless \
 && rm -rf /root/.cache/uv
RUN python -c "import torch; print('torch', torch.__version__)" && /opt/vision/bin/python -c "import depth_anything_3, transformers, cv2; print('vision ok')" \
 && du -sh /workspace/yt/tools/*/*/.venv /opt/vision /workspace/ComfyUI
