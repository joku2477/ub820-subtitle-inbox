ARG BUILD_FROM=ghcr.io/home-assistant/amd64-base:latest
FROM $BUILD_FROM
RUN apk add --no-cache python3 openssh-client openssh-keygen
COPY app /app
RUN chmod 644 /app/ufsput
CMD ["python3", "-u", "/app/app.py"]
