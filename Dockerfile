FROM debian:bookworm-slim
# إذا نسختك غير 4.8 غيّر الرقم هنا (مثلاً 4.4)
ARG GODOT_VERSION=4.8
RUN apt-get update && apt-get install -y --no-install-recommends wget unzip ca-certificates libfontconfig1 \
 && rm -rf /var/lib/apt/lists/*
RUN wget -q "https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}-stable/Godot_v${GODOT_VERSION}-stable_linux.x86_64.zip" -O /tmp/g.zip \
 && unzip -q /tmp/g.zip -d /tmp && mv /tmp/Godot_v${GODOT_VERSION}-stable_linux.x86_64 /usr/local/bin/godot \
 && chmod +x /usr/local/bin/godot && rm /tmp/g.zip
WORKDIR /app
COPY . /app
RUN godot --headless --path /app --import || true
CMD ["godot", "--headless", "--path", "/app", "--", "--server"]
