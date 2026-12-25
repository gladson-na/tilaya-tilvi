FROM python:3.12-slim
RUN apt-get update && apt-get install -y --no-install-recommends ffmpeg && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY . .
ENV PORT=10000
# one process, because limits and caches live in its memory; threads let people be served at the same time
CMD gunicorn -b 0.0.0.0:${PORT} --threads 8 --timeout 60 tilda.server:app
