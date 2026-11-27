FROM python:3.12-slim

RUN useradd -m -u 1000 user
USER user
ENV HOME=/home/user PATH=/home/user/.local/bin:$PATH PYTHONUNBUFFERED=1
WORKDIR /home/user/app

COPY --chown=user requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# Download LaMa and prepare the lean copy once, at build time (see prepare_model.py).
COPY --chown=user prepare_model.py .
RUN pip install --no-cache-dir "onnx>=1.17,<2.0" "huggingface_hub>=0.26" \
    && python prepare_model.py model \
    && rm -rf /home/user/.cache/huggingface \
    && pip uninstall -y onnx huggingface_hub

COPY --chown=user app.py .

# Render gives the port in $PORT.
CMD ["sh", "-c", "uvicorn app:app --host 0.0.0.0 --port ${PORT:-10000} --workers 1"]
