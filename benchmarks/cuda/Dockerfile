FROM nvidia/cuda:12.4.1-devel-ubuntu22.04

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
    ffmpeg python3 ca-certificates \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY hyperblur_cuda_bench.cu /app/
COPY server.py /app/

# Compile for NVIDIA L4 (sm_89 Ada Lovelace) + T4 (sm_75) + PTX forward-compat
RUN nvcc -O3 -std=c++17 \
    -gencode arch=compute_89,code=sm_89 \
    -gencode arch=compute_75,code=sm_75 \
    -gencode arch=compute_89,code=compute_89 \
    /app/hyperblur_cuda_bench.cu -o /app/hyperblur_cuda_bench

ENV PORT=8080
CMD ["python3", "/app/server.py"]
