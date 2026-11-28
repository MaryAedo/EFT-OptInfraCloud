#!/bin/bash
set -euo pipefail

dnf install -y docker
systemctl enable --now docker
docker run -d --restart always --name microservicio-frontend-mam -p 80:80 nginx:alpine
docker run -d --restart always --name microservicio-catalogo-mam -p 5000:80 kennethreitz/httpbin
