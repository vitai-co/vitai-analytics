# Deploy Umami on Runflare via Git/source.
# Instead of building the whole source, base on the official prebuilt
# image so the version is pinned and the build is just a light pull.
FROM ghcr.io/umami-software/umami:postgresql-latest

# Umami listens on 3000 inside the container.
EXPOSE 3000