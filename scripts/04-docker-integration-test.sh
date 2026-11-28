#!/usr/bin/env bash
set -euo pipefail

command -v docker >/dev/null || { echo "Se requiere Docker instalado." >&2; exit 1; }
command -v curl >/dev/null || { echo "Se requiere curl instalado." >&2; exit 1; }

for container_name in microservicio-frontend-mam microservicio-catalogo-mam; do
  if docker container inspect "$container_name" >/dev/null 2>&1; then
    echo "Ya existe un contenedor llamado $container_name; no se modificará." >&2
    exit 1
  fi
done

FRONTEND_ID=""
CATALOG_ID=""
TMP_DIR="$(mktemp -d)"
cleanup() {
  if [[ -n "$FRONTEND_ID" ]]; then
    docker rm -f "$FRONTEND_ID" >/dev/null 2>&1 || true
  fi
  if [[ -n "$CATALOG_ID" ]]; then
    docker rm -f "$CATALOG_ID" >/dev/null 2>&1 || true
  fi
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

FRONTEND_ID="$(docker run -d --name microservicio-frontend-mam -p 127.0.0.1:8080:80 nginx:alpine)"
CATALOG_ID="$(docker run -d --name microservicio-catalogo-mam -p 127.0.0.1:5000:80 kennethreitz/httpbin)"

for attempt in {1..30}; do
  if curl --fail --silent http://127.0.0.1:8080/ >/dev/null \
    && curl --fail --silent http://127.0.0.1:5000/get >/dev/null; then
    echo "Frontend y catálogo responden correctamente."
    break
  fi
  if (( attempt == 30 )); then
    echo "Los microservicios no respondieron dentro del tiempo esperado." >&2
    exit 1
  fi
  sleep 2
done

check_mount() {
  local mount_path="$1"
  local test_file

  test -d "$mount_path" || { echo "No existe el punto de montaje: $mount_path" >&2; return 1; }
  test_file="$(mktemp "$mount_path/.techmarket-test.XXXXXX")"
  printf 'TechMarket mount test\n' >"$test_file"
  grep -q 'TechMarket mount test' "$test_file"
  rm -f "$test_file"
  echo "Punto de montaje accesible: $mount_path"
}

if [[ -n "${EBS_MOUNT_PATH:-}" ]]; then
  check_mount "$EBS_MOUNT_PATH"
fi
if [[ -n "${EFS_MOUNT_PATH:-}" ]]; then
  check_mount "$EFS_MOUNT_PATH"
fi
if [[ -n "${S3_BUCKET:-}" || -n "${S3_TEST_KEY:-}" ]]; then
  : "${S3_BUCKET:?Define S3_BUCKET junto con S3_TEST_KEY}"
  : "${S3_TEST_KEY:?Define S3_TEST_KEY junto con S3_BUCKET}"
  command -v aws >/dev/null || { echo "Se requiere AWS CLI para comprobar S3." >&2; exit 1; }
  aws s3 cp "s3://${S3_BUCKET}/${S3_TEST_KEY}" "$TMP_DIR/s3-test"
  echo "Objeto S3 descargado correctamente."
fi
if [[ -n "${DB_ENDPOINT:-}" || -n "${DB_USER:-}" || -n "${DB_PASSWORD:-}" ]]; then
  : "${DB_ENDPOINT:?Define DB_ENDPOINT, DB_USER y DB_PASSWORD}"
  : "${DB_USER:?Define DB_ENDPOINT, DB_USER y DB_PASSWORD}"
  : "${DB_PASSWORD:?Define DB_ENDPOINT, DB_USER y DB_PASSWORD}"
  command -v mysql >/dev/null || { echo "Se requiere el cliente mysql para comprobar RDS." >&2; exit 1; }
  escaped_password="${DB_PASSWORD//\\/\\\\}"
  escaped_password="${escaped_password//\"/\\\"}"
  umask 077
  printf '[client]\nhost=%s\nuser=%s\npassword="%s"\nconnect-timeout=5\n' \
    "$DB_ENDPOINT" "$DB_USER" "$escaped_password" >"$TMP_DIR/mysql.cnf"
  mysql --defaults-extra-file="$TMP_DIR/mysql.cnf" -e 'SELECT 1' >/dev/null
  echo "Conexión a RDS verificada."
fi
