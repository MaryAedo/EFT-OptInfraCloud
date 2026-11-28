# TechMarket AWS — IaC y CI/CD

Infraestructura de referencia de tres capas para la evaluación CCY0011 de Duoc UC. Terraform es la fuente de verdad; los scripts de `scripts/` ejecutan despliegues por etapas o validaciones locales.

> **Costos y alcance:** NAT Gateway, RDS Multi-AZ, EFS, ALB y las instancias generan cargos mientras existan. AWS Academy puede restringir algunos servicios, tipos de instancia o permisos. Despliega sólo con créditos disponibles y ejecuta el teardown al terminar. Las acciones de deploy y destroy crean y eliminan recursos reales.

## Arquitectura

```text
                         Internet
                            |
                   ALB público (HTTP 80)
                    /               \
          Subnet pública 1       Subnet pública 2
          EC2 Linux / Windows     NAT Gateway + EIP
                    \               /
           ┌──────── VPC 10.0.0.0/16 ────────┐
           │                                 │
           │  Subnet privada 1  Subnet privada 2
           │   ASG / EFS         ASG / EFS
           │       \              /           │
           │       RDS MySQL Multi-AZ         │
           └─────────────────────────────────┘
                     S3 (assets)
```

Incluye VPC y subredes en `us-east-1a/b`, tablas de ruta pública/privada, EBS de 10 GiB y snapshot, EFS con dos mount targets, bucket S3 versionado con transición a Glacier después de 30 días, RDS MySQL, EC2 Linux/Windows, ALB y ASG de 2–4 instancias. Las instancias usan el perfil existente `LabInstanceProfile`; no se crean roles ni instance profiles IAM.

Los grupos de seguridad limitan el acceso de la aplicación al ALB y el de MySQL a la capa App. SSH/RDP **no quedan abiertos por defecto**: para habilitarlos, configura `management_cidr` con una IP/CIDR administrativa de confianza. No uses `0.0.0.0/0`.

## Requisitos

- AWS CLI v2, Terraform >= 1.10, Bash y (para la prueba local) Docker y curl.
- Credenciales temporales de AWS Academy Learner Lab activas en `us-east-1`.
- Permisos del rol existente `LabRole` para los recursos usados y un perfil de instancia existente llamado `LabInstanceProfile`.
- Una clave SSH RSA creada localmente. Nunca subas el archivo privado `.pem`.
- Para GitHub Actions: un bucket S3 de estado de Terraform creado previamente, cifrado y con versionado, fuera del estado que gestiona este proyecto.

## Despliegue local con Terraform

```bash
aws configure
aws configure set aws_session_token "$AWS_SESSION_TOKEN"
ssh-keygen -t rsa -b 2048 -f techmarket-ec2-key-mam.pem
export TF_VAR_ec2_public_key="$(cat techmarket-ec2-key-mam.pem.pub)"
read -rsp 'Contraseña RDS: ' TF_VAR_db_password; echo
export TF_VAR_db_password
export TF_STATE_BUCKET='nombre-del-bucket-de-estado-precreado'
cd terraform
terraform init -input=false \
  -backend-config="bucket=$TF_STATE_BUCKET" \
  -backend-config="key=techmarket/terraform.tfstate" \
  -backend-config="region=us-east-1" \
  -backend-config="encrypt=true"
terraform fmt -recursive
terraform validate
terraform plan
terraform apply
```

No guardes la contraseña en `terraform.tfvars`, el repositorio ni el historial del shell. En producción, prefiere inyectar `TF_VAR_db_password` desde un gestor de secretos. El estado de Terraform contiene datos sensibles; protégelo con cifrado, acceso restringido y versionado.

Para administrar SSH/RDP, establece `management_cidr` en `terraform.tfvars` o `TF_VAR_management_cidr` usando una IP fija con máscara `/32`. `terraform/terraform.tfvars.example` es una plantilla, no contiene claves utilizables. El nombre del bucket S3 debe ser globalmente único; personaliza `s3_bucket_name` si ya está ocupado.

El backend S3 requiere un bucket remoto creado previamente, cifrado, versionado y con acceso restringido. Terraform usa el bloqueo nativo de objetos S3; el rol de ejecución necesita permisos de lectura/escritura y bloqueo sobre dicho bucket. Configura `TF_STATE_BUCKET` antes de `terraform init` y usa el mismo backend en todos los despliegues. No elimines el bucket externo de estado al ejecutar el teardown.

## Scripts

Los scripts `01` a `03` aplican subconjuntos de recursos Terraform y por ello comparten el mismo estado y variables. Para el despliegue completo, el método recomendado es un único `terraform apply` como arriba. Las operaciones `-target` se ofrecen para ejecución por fases y no deben sustituir el plan completo.

La [bitácora técnica de comandos AWS CLI](scripts/README.md) documenta las etapas de red, seguridad, almacenamiento, cómputo, validación y limpieza con sus Indicadores de Logro.

```bash
aws sts get-caller-identity
./scripts/01-network-security.sh
./scripts/02-storage-rds-s3.sh
./scripts/03-compute-asg-alb.sh
./scripts/04-docker-integration-test.sh
./scripts/99-teardown-cleanup.sh
```

`02-storage-rds-s3.sh` exige `TF_VAR_db_password`. La prueba Docker crea contenedores locales enlazados sólo a `127.0.0.1` y los elimina al finalizar. Para comprobar recursos reales opcionalmente, define `EBS_MOUNT_PATH` y/o `EFS_MOUNT_PATH` como directorios ya montados; `S3_BUCKET` y `S3_TEST_KEY` para descargar un objeto de prueba; y `DB_ENDPOINT`, `DB_USER` y `DB_PASSWORD` para ejecutar `SELECT 1` (requiere cliente `mysql`). Para destruir, se solicita confirmación explícita. `force_destroy` vacía y elimina el bucket de assets administrado por Terraform; el bucket externo de estado no se elimina.

## GitHub Actions

`deploy-techmarket.yml` valida ShellCheck y Terraform, crea un plan y aplica automáticamente en cada push a `main`. `destroy-techmarket.yml` sólo se ejecuta manualmente desde **Actions → Destroy TechMarket → Run workflow** y elimina la infraestructura del estado configurado.

En **Settings → Secrets and variables → Actions**, agrega los siguientes **repository secrets** con los valores temporales vigentes de Learner Lab:

1. `AWS_ACCESS_KEY_ID`
2. `AWS_SECRET_ACCESS_KEY`
3. `AWS_SESSION_TOKEN` (obligatorio para credenciales STS temporales)
4. `DB_PASSWORD`

Agrega también estas **repository variables** (no son secretos):

- `TF_STATE_BUCKET`: nombre del bucket remoto de estado que ya existe, en `us-east-1`.
- `TF_VAR_EC2_PUBLIC_KEY`: clave pública OpenSSH para las instancias (no la clave privada).

La acción `aws-actions/configure-aws-credentials@v4` consume las tres credenciales AWS; `DB_PASSWORD` se inyecta como variable sensible de Terraform. Renueva los secretos STS al expirar la sesión de Learner Lab. Protege la rama `main` y limita quién puede actualizar los secretos, las variables y disparar acciones.

## Gobernanza y limpieza

- Revisa `terraform plan` y el costo estimado antes de cada despliegue. Multi-AZ, NAT, EFS y balanceadores pueden consumir rápidamente los créditos.
- Usa sólo la región `us-east-1` y detén la sesión de Learner Lab cuando termines.
- Destruye con `terraform destroy` o ejecuta el workflow manual de destrucción mientras las credenciales temporales estén vigentes.
- El borrado de la base omite el snapshot final y el bucket de assets se vacía durante la destrucción. Conserva cualquier dato que necesites antes de destruir.
- El script `99-teardown-cleanup.sh` destruye los recursos del estado Terraform; verifica primero que el workspace/estado corresponda a este proyecto.
