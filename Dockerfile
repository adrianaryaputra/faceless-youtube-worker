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

# Voice and vision environments share the image's PyTorch (the lock files pin the same 2.15.0 CUDA build), so the
# multi-gigabyte torch and CUDA packages are stored once. Each environment is built in full, then its private copy of
# torch, triton and the nvidia libraries is removed and the environment is allowed to see the system packages.
ENV UV_PYTHON=/usr/bin/python3
COPY voice/tts /workspace/yt/tools/tts/qwen3-tts
COPY voice/asr /workspace/yt/tools/stt/qwen3-asr
RUN set -e; cd /workspace/yt; \
    slim() { sed -i 's/include-system-site-packages = false/include-system-site-packages = true/' "$1/pyvenv.cfg"; \
             uv pip uninstall -q --python "$1/bin/python" torch triton \
               $(uv pip list --python "$1/bin/python" --format freeze | grep -iE '^(nvidia-|cuda-)' | cut -d= -f1) || true; }; \
    for p in tools/tts/qwen3-tts tools/stt/qwen3-asr; do uv sync -q --frozen --project $p && slim $p/.venv; done; \
    uv venv -q /opt/vision && uv pip install -q --python /opt/vision/bin/python \
      "git+https://github.com/ByteDance-Seed/Depth-Anything-3" transformers timm kornia einops addict opencv-python-headless \
      && slim /opt/vision; \
    rm -rf /root/.cache/uv /root/.cache/pip

# uv must not "repair" the slimmed environments by downloading torch again
RUN echo 'UV_NO_SYNC=1' >> /etc/environment \
 && sed -i '1i export UV_NO_SYNC=1 HF_HOME=/workspace/hf' /root/.bashrc \
 && echo "faceless-youtube-worker" > /opt/worker-image
ENV UV_NO_SYNC=1
RUN python -c "import torch; print('torch', torch.__version__)" \
 && cd /workspace/yt \
 && uv run -q --frozen --project tools/tts/qwen3-tts python -c "import torch, qwen_tts; print('tts ok', torch.__version__, torch.__file__)" \
 && uv run -q --frozen --project tools/stt/qwen3-asr python -c "import torch, qwen_asr; print('asr ok', torch.__version__, torch.__file__)" \
 && /opt/vision/bin/python -c "import torch; from depth_anything_3.api import DepthAnything3; import transformers, cv2, torchvision; print('vision ok', torch.__version__, torch.__file__)" \
 && du -sh /workspace/yt/tools/*/*/.venv /opt/vision /workspace/ComfyUI
