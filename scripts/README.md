# Bitácora técnica AWS CLI — TechMarket

Registro reproducible de comandos para despliegue, validación y desmantelamiento de TechMarket, correspondiente a **CCY0011 — Infraestructura Cloud, Duoc UC**. Se organiza por etapas e Indicadores de Logro (IL) y usa los nombres y parámetros definidos para esta arquitectura.

> **Precaución:** estos comandos crean recursos reales y pueden generar cargos. Ejecútalos sólo en la cuenta y región correctas, con credenciales vigentes y permisos suficientes. Los bloques de despliegue deben ejecutarse en orden y en la misma sesión Bash para conservar los identificadores exportados. La limpieza elimina recursos y datos; revisa la cuenta, los nombres y el contenido del bucket antes de ejecutarla.
>
> Las reglas SSH/RDP de gestión usan un CIDR administrativo solicitado al operador. No lo reemplaces por `0.0.0.0/0`. La contraseña de RDS se solicita sin mostrarla y no se incluye en el repositorio ni en el historial del shell.
>
> Esta bitácora complementa el despliegue Terraform documentado en el README principal; no reemplaza el estado de Terraform ni debe mezclarse con recursos que éste administre.

## 1. Red Cloud Multi-AZ — IL 1.1, IL 1.3, IL 1.4

Crea la VPC, subredes públicas y privadas en dos zonas, IGW, NAT con Elastic IP y tablas de rutas. La ruta privada se crea después de que AWS indique que el NAT Gateway está disponible.

```bash
set -euo pipefail
export AWS_DEFAULT_REGION=us-east-1

ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)

VPC_ID=$(aws ec2 create-vpc \
  --cidr-block 10.0.0.0/16 \
  --tag-specifications 'ResourceType=vpc,Tags=[{Key=Name,Value=TechMarket-VPC-MAM}]' \
  --query 'Vpc.VpcId' --output text)
export VPC_ID
aws ec2 modify-vpc-attribute --vpc-id "$VPC_ID" --enable-dns-hostnames '{"Value":true}'
aws ec2 modify-vpc-attribute --vpc-id "$VPC_ID" --enable-dns-support '{"Value":true}'

SUBNET_PUB1_ID=$(aws ec2 create-subnet \
  --vpc-id "$VPC_ID" --cidr-block 10.0.1.0/24 --availability-zone us-east-1a \
  --tag-specifications 'ResourceType=subnet,Tags=[{Key=Name,Value=TechMarket-Subnet-Public1-MAM}]' \
  --query 'Subnet.SubnetId' --output text)
SUBNET_PUB2_ID=$(aws ec2 create-subnet \
  --vpc-id "$VPC_ID" --cidr-block 10.0.2.0/24 --availability-zone us-east-1b \
  --tag-specifications 'ResourceType=subnet,Tags=[{Key=Name,Value=TechMarket-Subnet-Public2-MAM}]' \
  --query 'Subnet.SubnetId' --output text)
SUBNET_PRIV1_ID=$(aws ec2 create-subnet \
  --vpc-id "$VPC_ID" --cidr-block 10.0.3.0/24 --availability-zone us-east-1a \
  --tag-specifications 'ResourceType=subnet,Tags=[{Key=Name,Value=TechMarket-Subnet-Private1-MAM}]' \
  --query 'Subnet.SubnetId' --output text)
SUBNET_PRIV2_ID=$(aws ec2 create-subnet \
  --vpc-id "$VPC_ID" --cidr-block 10.0.4.0/24 --availability-zone us-east-1b \
  --tag-specifications 'ResourceType=subnet,Tags=[{Key=Name,Value=TechMarket-Subnet-Private2-MAM}]' \
  --query 'Subnet.SubnetId' --output text)
export SUBNET_PUB1_ID SUBNET_PUB2_ID SUBNET_PRIV1_ID SUBNET_PRIV2_ID

aws ec2 modify-subnet-attribute --subnet-id "$SUBNET_PUB1_ID" --map-public-ip-on-launch
aws ec2 modify-subnet-attribute --subnet-id "$SUBNET_PUB2_ID" --map-public-ip-on-launch

IGW_ID=$(aws ec2 create-internet-gateway \
  --tag-specifications 'ResourceType=internet-gateway,Tags=[{Key=Name,Value=TechMarket-IGW-MAM}]' \
  --query 'InternetGateway.InternetGatewayId' --output text)
export IGW_ID
aws ec2 attach-internet-gateway --vpc-id "$VPC_ID" --internet-gateway-id "$IGW_ID"

ALLOC_ID=$(aws ec2 allocate-address \
  --domain vpc \
  --tag-specifications 'ResourceType=elastic-ip,Tags=[{Key=Name,Value=TechMarket-EIP-NAT-MAM}]' \
  --query AllocationId --output text)
export ALLOC_ID
NAT_GW_ID=$(aws ec2 create-nat-gateway \
  --subnet-id "$SUBNET_PUB1_ID" --allocation-id "$ALLOC_ID" \
  --tag-specifications 'ResourceType=natgateway,Tags=[{Key=Name,Value=TechMarket-NAT-GW-MAM}]' \
  --query NatGateway.NatGatewayId --output text)
export NAT_GW_ID

RT_PUB_ID=$(aws ec2 create-route-table \
  --vpc-id "$VPC_ID" \
  --tag-specifications 'ResourceType=route-table,Tags=[{Key=Name,Value=TechMarket-RT-Public-MAM}]' \
  --query RouteTable.RouteTableId --output text)
export RT_PUB_ID
aws ec2 create-route --route-table-id "$RT_PUB_ID" \
  --destination-cidr-block 0.0.0.0/0 --gateway-id "$IGW_ID"
aws ec2 associate-route-table --subnet-id "$SUBNET_PUB1_ID" --route-table-id "$RT_PUB_ID"
aws ec2 associate-route-table --subnet-id "$SUBNET_PUB2_ID" --route-table-id "$RT_PUB_ID"

aws ec2 wait nat-gateway-available --nat-gateway-ids "$NAT_GW_ID"
RT_PRIV_ID=$(aws ec2 create-route-table \
  --vpc-id "$VPC_ID" \
  --tag-specifications 'ResourceType=route-table,Tags=[{Key=Name,Value=TechMarket-RT-Private-MAM}]' \
  --query RouteTable.RouteTableId --output text)
export RT_PRIV_ID
aws ec2 create-route --route-table-id "$RT_PRIV_ID" \
  --destination-cidr-block 0.0.0.0/0 --nat-gateway-id "$NAT_GW_ID"
aws ec2 associate-route-table --subnet-id "$SUBNET_PRIV1_ID" --route-table-id "$RT_PRIV_ID"
aws ec2 associate-route-table --subnet-id "$SUBNET_PRIV2_ID" --route-table-id "$RT_PRIV_ID"
```

## 2. Seguridad Perimetral Encadenada — IL 1.4, IL 3.4

El ALB recibe HTTP público; App acepta tráfico sólo desde el SG del ALB, además de gestión desde el CIDR administrativo ingresado; DB acepta MySQL sólo desde App. Se agrega un SG dedicado para NFS de EFS.

```bash
read -r -p "CIDR administrativo confiable para SSH/RDP (por ejemplo, IP/32): " ADMIN_CIDR
if [[ "$ADMIN_CIDR" == "0.0.0.0/0" || -z "$ADMIN_CIDR" ]]; then
  printf 'Debe especificarse un CIDR administrativo restringido; no se permiten SSH/RDP públicos.\n' >&2
  exit 1
fi
export ADMIN_CIDR

SG_ALB_ID=$(aws ec2 create-security-group \
  --group-name TechMarket-SG-ALB-MAM \
  --description "Security Group para Load Balancer TechMarket" \
  --vpc-id "$VPC_ID" --query GroupId --output text)
export SG_ALB_ID
aws ec2 create-tags --resources "$SG_ALB_ID" --tags Key=Name,Value=TechMarket-SG-ALB-MAM
aws ec2 authorize-security-group-ingress --group-id "$SG_ALB_ID" \
  --protocol tcp --port 80 --cidr 0.0.0.0/0

SG_APP_ID=$(aws ec2 create-security-group \
  --group-name TechMarket-SG-App-MAM \
  --description "Security Group para Servidores de Aplicacion TechMarket" \
  --vpc-id "$VPC_ID" --query GroupId --output text)
export SG_APP_ID
aws ec2 create-tags --resources "$SG_APP_ID" --tags Key=Name,Value=TechMarket-SG-App-MAM
aws ec2 authorize-security-group-ingress --group-id "$SG_APP_ID" \
  --protocol tcp --port 80 --source-group "$SG_ALB_ID"
aws ec2 authorize-security-group-ingress --group-id "$SG_APP_ID" \
  --protocol tcp --port 8080 --source-group "$SG_ALB_ID"
aws ec2 authorize-security-group-ingress --group-id "$SG_APP_ID" \
  --protocol tcp --port 22 --cidr "$ADMIN_CIDR"
aws ec2 authorize-security-group-ingress --group-id "$SG_APP_ID" \
  --protocol tcp --port 3389 --cidr "$ADMIN_CIDR"

SG_DB_ID=$(aws ec2 create-security-group \
  --group-name TechMarket-SG-DB-MAM \
  --description "Security Group para Base de Datos RDS TechMarket" \
  --vpc-id "$VPC_ID" --query GroupId --output text)
export SG_DB_ID
aws ec2 create-tags --resources "$SG_DB_ID" --tags Key=Name,Value=TechMarket-SG-DB-MAM
aws ec2 authorize-security-group-ingress --group-id "$SG_DB_ID" \
  --protocol tcp --port 3306 --source-group "$SG_APP_ID"

SG_EFS_ID=$(aws ec2 create-security-group \
  --group-name TechMarket-SG-EFS-MAM \
  --description "Security Group NFS para EFS TechMarket" \
  --vpc-id "$VPC_ID" --query GroupId --output text)
export SG_EFS_ID
aws ec2 create-tags --resources "$SG_EFS_ID" --tags Key=Name,Value=TechMarket-SG-EFS-MAM
aws ec2 authorize-security-group-ingress --group-id "$SG_EFS_ID" \
  --protocol tcp --port 2049 --source-group "$SG_APP_ID"
```

## 3. Almacenamiento y Base de Datos Relacional — IL 2.2, IL 2.3, IL 2.4, IL 2.5

Crea EBS cifrado y su snapshot, EFS cifrado con mount targets privados, S3 versionado con transición a Glacier y RDS MySQL privado. El cifrado de RDS usa la clave KMS administrada por AWS para RDS. El nombre del bucket incluye el ID de cuenta para reducir colisiones con nombres globales.

```bash
EBS_VOL_ID=$(aws ec2 create-volume \
  --availability-zone us-east-1a --size 10 --volume-type gp3 --encrypted \
  --tag-specifications 'ResourceType=volume,Tags=[{Key=Name,Value=TechMarket-EBS-Data-MAM}]' \
  --query VolumeId --output text)
export EBS_VOL_ID
aws ec2 wait volume-available --volume-ids "$EBS_VOL_ID"
SNAPSHOT_ID=$(aws ec2 create-snapshot \
  --volume-id "$EBS_VOL_ID" \
  --description "Snapshot inicial de datos TechMarket" \
  --tag-specifications 'ResourceType=snapshot,Tags=[{Key=Name,Value=TechMarket-EBS-Snap-MAM}]' \
  --query SnapshotId --output text)
export SNAPSHOT_ID
aws ec2 wait snapshot-completed --snapshot-ids "$SNAPSHOT_ID"

EFS_ID=$(aws efs create-file-system \
  --creation-token techmarket-efs-mam \
  --performance-mode generalPurpose --throughput-mode bursting --encrypted \
  --tags Key=Name,Value=techmarket-efs-mam \
  --query FileSystemId --output text)
export EFS_ID
aws efs wait file-system-available --file-system-id "$EFS_ID"
MT1_ID=$(aws efs create-mount-target \
  --file-system-id "$EFS_ID" --subnet-id "$SUBNET_PRIV1_ID" \
  --security-groups "$SG_EFS_ID" --query MountTargetId --output text)
MT2_ID=$(aws efs create-mount-target \
  --file-system-id "$EFS_ID" --subnet-id "$SUBNET_PRIV2_ID" \
  --security-groups "$SG_EFS_ID" --query MountTargetId --output text)
aws efs wait mount-target-available --mount-target-id "$MT1_ID"
aws efs wait mount-target-available --mount-target-id "$MT2_ID"

BUCKET_NAME="techmarket-catalog-assets-mam-${ACCOUNT_ID}"
export BUCKET_NAME
aws s3api create-bucket --bucket "$BUCKET_NAME" --region us-east-1
aws s3api put-bucket-versioning --bucket "$BUCKET_NAME" \
  --versioning-configuration Status=Enabled
aws s3api put-bucket-lifecycle-configuration --bucket "$BUCKET_NAME" \
  --lifecycle-configuration '{
    "Rules": [{
      "ID": "TransicionGlacier-MAM",
      "Status": "Enabled",
      "Filter": {},
      "Transitions": [{"Days": 30, "StorageClass": "GLACIER"}]
    }]
  }'

aws rds create-db-subnet-group \
  --db-subnet-group-name techmarket-db-subnet-group-mam \
  --db-subnet-group-description "Subnet group privado para RDS TechMarket" \
  --subnet-ids "$SUBNET_PRIV1_ID" "$SUBNET_PRIV2_ID"
aws rds describe-db-subnet-groups \
  --db-subnet-group-name techmarket-db-subnet-group-mam \
  --query 'DBSubnetGroups[0].Subnets[*].SubnetAvailabilityZone.Name' --output table

read -r -s -p "Contraseña maestra para RDS: " DB_PASSWORD
printf '\n'
aws ssm put-parameter \
  --name /techmarket/db/password --value "$DB_PASSWORD" \
  --type SecureString --overwrite
aws rds create-db-instance \
  --db-instance-identifier techmarket-db-prod-mam \
  --allocated-storage 20 --storage-type gp2 --storage-encrypted \
  --db-instance-class db.t3.micro --engine mysql --engine-version 8.0 \
  --master-username admin_techmarket --master-user-password "$DB_PASSWORD" \
  --vpc-security-group-ids "$SG_DB_ID" \
  --db-subnet-group-name techmarket-db-subnet-group-mam \
  --backup-retention-period 7 --no-publicly-accessible --no-multi-az \
  --tags Key=Name,Value=TechMarket-RDS-MySQL-MAM
unset DB_PASSWORD
aws rds wait db-instance-available --db-instance-identifier techmarket-db-prod-mam
aws rds modify-db-instance \
  --db-instance-identifier techmarket-db-prod-mam \
  --multi-az --apply-immediately
aws rds wait db-instance-available --db-instance-identifier techmarket-db-prod-mam
aws rds describe-db-instances \
  --db-instance-identifier techmarket-db-prod-mam \
  --query 'DBInstances[0].[DBInstanceStatus,MultiAZ,AvailabilityZone,SecondaryAvailabilityZone,DBInstanceClass,AllocatedStorage,StorageType,StorageEncrypted]' \
  --output table
```

La tabla de subredes muestra las zonas disponibles para RDS; la última consulta verifica `MultiAZ`, zona primaria y zona secundaria asignada por el servicio. La contraseña se guarda como `SecureString` en Parameter Store, pero evita imprimirla o copiarla a logs.

## 4. Cómputo Multi-OS, ALB y Auto Scaling Group — IL 3.1, IL 3.2

Obtiene AMIs vigentes de Amazon Linux 2023 y Windows Server 2022 desde el catálogo de Amazon, crea las instancias de prueba y configura el ALB y el ASG privado multi-AZ.

```bash
aws ec2 create-key-pair \
  --key-name techmarket-ec2-key-mam \
  --query KeyMaterial --output text > techmarket-ec2-key-mam.pem
chmod 400 techmarket-ec2-key-mam.pem

AMI_LINUX=$(aws ec2 describe-images \
  --owners amazon \
  --filters 'Name=name,Values=al2023-ami-2023.*-kernel-*-x86_64' \
    'Name=architecture,Values=x86_64' 'Name=state,Values=available' \
  --query 'sort_by(Images,&CreationDate)[-1].ImageId' --output text)
AMI_WIN=$(aws ec2 describe-images \
  --owners amazon \
  --filters 'Name=name,Values=Windows_Server-2022-English-Full-Base-*' \
    'Name=architecture,Values=x86_64' 'Name=state,Values=available' \
  --query 'sort_by(Images,&CreationDate)[-1].ImageId' --output text)
printf 'AMI Amazon Linux 2023: %s\nAMI Windows Server 2022: %s\n' "$AMI_LINUX" "$AMI_WIN"

EC2_LINUX_ID=$(aws ec2 run-instances \
  --image-id "$AMI_LINUX" --instance-type t2.micro \
  --key-name techmarket-ec2-key-mam --security-group-ids "$SG_APP_ID" \
  --subnet-id "$SUBNET_PUB1_ID" --iam-instance-profile Name=LabInstanceProfile \
  --associate-public-ip-address \
  --tag-specifications 'ResourceType=instance,Tags=[{Key=Name,Value=TechMarket-EC2-Linux-MAM}]' \
  --query 'Instances[0].InstanceId' --output text)
EC2_WIN_ID=$(aws ec2 run-instances \
  --image-id "$AMI_WIN" --instance-type t2.micro \
  --key-name techmarket-ec2-key-mam --security-group-ids "$SG_APP_ID" \
  --subnet-id "$SUBNET_PUB2_ID" --iam-instance-profile Name=LabInstanceProfile \
  --associate-public-ip-address \
  --tag-specifications 'ResourceType=instance,Tags=[{Key=Name,Value=TechMarket-EC2-Win-MAM}]' \
  --query 'Instances[0].InstanceId' --output text)
export EC2_LINUX_ID EC2_WIN_ID

TG_ARN=$(aws elbv2 create-target-group \
  --name tg-techmarket-app-mam --protocol HTTP --port 80 --vpc-id "$VPC_ID" \
  --health-check-protocol HTTP --health-check-path / \
  --query 'TargetGroups[0].TargetGroupArn' --output text)
export TG_ARN
ALB_ARN=$(aws elbv2 create-load-balancer \
  --name alb-techmarket-mam --subnets "$SUBNET_PUB1_ID" "$SUBNET_PUB2_ID" \
  --security-groups "$SG_ALB_ID" --scheme internet-facing --type application \
  --query 'LoadBalancers[0].LoadBalancerArn' --output text)
export ALB_ARN
aws elbv2 wait load-balancer-available --load-balancer-arns "$ALB_ARN"
aws elbv2 create-listener \
  --load-balancer-arn "$ALB_ARN" --protocol HTTP --port 80 \
  --default-actions "Type=forward,TargetGroupArn=${TG_ARN}"

cat > userdata.sh <<'USERDATA'
#!/bin/bash
dnf update -y
dnf install -y docker
systemctl enable --now docker
docker run -d --restart always -p 80:80 --name techmarket-nginx nginx:alpine
USERDATA
USERDATA_B64=$(base64 -w 0 userdata.sh)
aws ec2 create-launch-template \
  --launch-template-name lt-techmarket-mam \
  --version-description "Version 1 plantilla TechMarket" \
  --launch-template-data "{
    \"ImageId\":\"${AMI_LINUX}\",
    \"InstanceType\":\"t2.micro\",
    \"KeyName\":\"techmarket-ec2-key-mam\",
    \"SecurityGroupIds\":[\"${SG_APP_ID}\"],
    \"IamInstanceProfile\":{\"Name\":\"LabInstanceProfile\"},
    \"UserData\":\"${USERDATA_B64}\"
  }"
rm -f userdata.sh

aws autoscaling create-auto-scaling-group \
  --auto-scaling-group-name asg-techmarket-mam \
  --launch-template LaunchTemplateName=lt-techmarket-mam,Version=1 \
  --min-size 2 --max-size 4 --desired-capacity 2 \
  --vpc-zone-identifier "${SUBNET_PRIV1_ID},${SUBNET_PRIV2_ID}" \
  --target-group-arns "$TG_ARN"
aws autoscaling put-scaling-policy \
  --auto-scaling-group-name asg-techmarket-mam \
  --policy-name TargetTracking-CPU70 \
  --policy-type TargetTrackingScaling \
  --target-tracking-configuration '{
    "TargetValue": 70.0,
    "PredefinedMetricSpecification": {
      "PredefinedMetricType": "ASGAverageCPUUtilization"
    }
  }'
```

`t2.micro` y `LabInstanceProfile` dependen de disponibilidad y permisos en la cuenta Learner Lab. El archivo PEM es privado: no lo subas al repositorio ni lo compartas.

## 5. Integración Funcional y Microservicios Docker — IL 3.3, IL 3.4, IL 3.5

Conecta por SSH a la instancia Linux, comprueba el puerto MySQL y una consulta real, verifica S3 con el perfil IAM de la instancia y ejecuta los dos contenedores solicitados. El endpoint de RDS y la IP pública se obtienen de AWS, no se escriben como valores ficticios.

```bash
LINUX_PUBLIC_IP=$(aws ec2 describe-instances \
  --instance-ids "$EC2_LINUX_ID" \
  --query 'Reservations[0].Instances[0].PublicIpAddress' --output text)
DB_ENDPOINT=$(aws rds describe-db-instances \
  --db-instance-identifier techmarket-db-prod-mam \
  --query 'DBInstances[0].Endpoint.Address' --output text)
printf 'Instancia Linux: %s\nEndpoint RDS: %s\n' "$LINUX_PUBLIC_IP" "$DB_ENDPOINT"

ssh -i techmarket-ec2-key-mam.pem -o IdentitiesOnly=yes \
  "ec2-user@${LINUX_PUBLIC_IP}"
```

Instala las herramientas de prueba y Docker en la instancia Amazon Linux 2023:

```bash
ssh -i techmarket-ec2-key-mam.pem -o IdentitiesOnly=yes \
  "ec2-user@${LINUX_PUBLIC_IP}" \
  "sudo dnf install -y docker nmap-ncat mariadb105 && sudo systemctl enable --now docker"
```

Desde la terminal local, valida la conectividad y la autenticación a través de SSH. `mysql -p` solicita la contraseña de manera interactiva.

```bash
ssh -i techmarket-ec2-key-mam.pem -o IdentitiesOnly=yes -t \
  "ec2-user@${LINUX_PUBLIC_IP}" \
  "nc -vz '${DB_ENDPOINT}' 3306 && mysql --host='${DB_ENDPOINT}' --user=admin_techmarket -p -e 'SELECT 1;'"
```

Desde la terminal local, sube un archivo de prueba usando la identidad IAM de la instancia y lista el bucket:

```bash
printf 'Evidencia de prueba TechMarket\n' > test_evidencia_ep5.txt
ssh -i techmarket-ec2-key-mam.pem -o IdentitiesOnly=yes \
  "ec2-user@${LINUX_PUBLIC_IP}" \
  "aws s3 cp - s3://${BUCKET_NAME}/test_evidencia_ep5.txt" \
  < test_evidencia_ep5.txt
ssh -i techmarket-ec2-key-mam.pem -o IdentitiesOnly=yes \
  "ec2-user@${LINUX_PUBLIC_IP}" \
  "aws s3 ls s3://${BUCKET_NAME}/"
rm -f test_evidencia_ep5.txt
```

En la instancia Linux, ejecuta los contenedores con `sudo` (la imagen `httpd:alpine` expone HTTP en el puerto 80 del contenedor):

```bash
sudo docker run -d \
  --name microservicio-frontend-mam \
  -p 8080:80 \
  --restart always \
  nginx:alpine

sudo docker run -d \
  --name microservicio-catalogo-mam \
  -p 5000:80 \
  --restart always \
  httpd:alpine

sudo docker ps
```

## 6. Gobernanza Financiera y Limpieza Ordenada — IL 1.2

El siguiente bloque elimina los recursos de esta bitácora en orden inverso de dependencias. Primero elimina versiones y marcadores del bucket S3, ya que un bucket versionado no se vacía completamente con `aws s3 rb --force` por sí solo. Requiere AWS CLI, Bash y `jq`.

```bash
set -euo pipefail
export AWS_DEFAULT_REGION=us-east-1
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
BUCKET_NAME="techmarket-catalog-assets-mam-${ACCOUNT_ID}"

# ASG, instancias administradas y Launch Template
aws autoscaling delete-auto-scaling-group \
  --auto-scaling-group-name asg-techmarket-mam --force-delete
aws autoscaling wait group-not-exists \
  --auto-scaling-group-names asg-techmarket-mam
aws ec2 delete-launch-template --launch-template-name lt-techmarket-mam

# ALB y Target Group
ALB_ARN=$(aws elbv2 describe-load-balancers --names alb-techmarket-mam \
  --query 'LoadBalancers[0].LoadBalancerArn' --output text 2>/dev/null || true)
if [[ -n "$ALB_ARN" && "$ALB_ARN" != "None" ]]; then
  aws elbv2 delete-load-balancer --load-balancer-arn "$ALB_ARN"
  aws elbv2 wait load-balancers-deleted --load-balancer-arns "$ALB_ARN"
fi
TG_ARN=$(aws elbv2 describe-target-groups --names tg-techmarket-app-mam \
  --query 'TargetGroups[0].TargetGroupArn' --output text 2>/dev/null || true)
if [[ -n "$TG_ARN" && "$TG_ARN" != "None" ]]; then
  aws elbv2 delete-target-group --target-group-arn "$TG_ARN"
fi

# Instancias EC2 de prueba
INSTANCE_IDS=$(aws ec2 describe-instances \
  --filters 'Name=tag:Name,Values=TechMarket-EC2-Linux-MAM,TechMarket-EC2-Win-MAM' \
    'Name=instance-state-name,Values=pending,running,stopping,stopped' \
  --query 'Reservations[].Instances[].InstanceId' --output text)
if [[ -n "$INSTANCE_IDS" && "$INSTANCE_IDS" != "None" ]]; then
  aws ec2 terminate-instances --instance-ids $INSTANCE_IDS
  aws ec2 wait instance-terminated --instance-ids $INSTANCE_IDS
fi

# EBS Snapshot y volumen
SNAPSHOT_ID=$(aws ec2 describe-snapshots --owner-ids self \
  --filters 'Name=tag:Name,Values=TechMarket-EBS-Snap-MAM' \
  --query 'Snapshots[0].SnapshotId' --output text)
if [[ -n "$SNAPSHOT_ID" && "$SNAPSHOT_ID" != "None" ]]; then
  aws ec2 delete-snapshot --snapshot-id "$SNAPSHOT_ID"
fi
EBS_VOL_ID=$(aws ec2 describe-volumes \
  --filters 'Name=tag:Name,Values=TechMarket-EBS-Data-MAM' \
  --query 'Volumes[0].VolumeId' --output text)
if [[ -n "$EBS_VOL_ID" && "$EBS_VOL_ID" != "None" ]]; then
  aws ec2 delete-volume --volume-id "$EBS_VOL_ID"
fi

# RDS y DB Subnet Group
aws rds delete-db-instance \
  --db-instance-identifier techmarket-db-prod-mam \
  --skip-final-snapshot --delete-automated-backups
aws rds wait db-instance-deleted \
  --db-instance-identifier techmarket-db-prod-mam
aws rds delete-db-subnet-group \
  --db-subnet-group-name techmarket-db-subnet-group-mam
aws ssm delete-parameter --name /techmarket/db/password

# EFS: Mount Targets antes que el sistema de archivos
EFS_ID=$(aws efs describe-file-systems \
  --query 'FileSystems[?Name==`techmarket-efs-mam`].FileSystemId | [0]' \
  --output text)
if [[ -n "$EFS_ID" && "$EFS_ID" != "None" ]]; then
  MT_IDS=$(aws efs describe-mount-targets --file-system-id "$EFS_ID" \
    --query 'MountTargets[].MountTargetId' --output text)
  if [[ -n "$MT_IDS" && "$MT_IDS" != "None" ]]; then
    for MT_ID in $MT_IDS; do
      aws efs delete-mount-target --mount-target-id "$MT_ID"
      aws efs wait mount-target-not-found --mount-target-id "$MT_ID"
    done
  fi
  aws efs delete-file-system --file-system-id "$EFS_ID"
fi

# Bucket S3 versionado: eliminar objetos y Delete Markers, luego el bucket
if aws s3api head-bucket --bucket "$BUCKET_NAME" 2>/dev/null; then
  KEY_MARKER=""
  VERSION_MARKER=""
  while true; do
    LIST_ARGS=(--bucket "$BUCKET_NAME" --max-keys 1000 --no-paginate)
    if [[ -n "$KEY_MARKER" ]]; then
      LIST_ARGS+=(--key-marker "$KEY_MARKER")
    fi
    if [[ -n "$VERSION_MARKER" ]]; then
      LIST_ARGS+=(--version-id-marker "$VERSION_MARKER")
    fi
    VERSION_PAGE=$(aws s3api list-object-versions "${LIST_ARGS[@]}" --output json)
    DELETE_BATCH=$(jq -c \
      '{Objects: ((.Versions // []) + (.DeleteMarkers // []) | map({Key,VersionId}))}' \
      <<< "$VERSION_PAGE")
    if [[ "$(jq '.Objects | length' <<< "$DELETE_BATCH")" -gt 0 ]]; then
      aws s3api delete-objects --bucket "$BUCKET_NAME" --delete "$DELETE_BATCH"
    fi
    if [[ "$(jq -r '.IsTruncated' <<< "$VERSION_PAGE")" != "true" ]]; then
      break
    fi
    KEY_MARKER=$(jq -r '.NextKeyMarker' <<< "$VERSION_PAGE")
    VERSION_MARKER=$(jq -r '.NextVersionIdMarker // empty' <<< "$VERSION_PAGE")
  done
  aws s3 rb "s3://${BUCKET_NAME}" --force
fi

# NAT Gateway y Elastic IP
NAT_GW_ID=$(aws ec2 describe-nat-gateways \
  --filter 'Name=tag:Name,Values=TechMarket-NAT-GW-MAM' \
    'Name=state,Values=available,pending,failed' \
  --query 'NatGateways[0].NatGatewayId' --output text)
if [[ -n "$NAT_GW_ID" && "$NAT_GW_ID" != "None" ]]; then
  aws ec2 delete-nat-gateway --nat-gateway-id "$NAT_GW_ID"
  aws ec2 wait nat-gateway-deleted --nat-gateway-ids "$NAT_GW_ID"
fi
ALLOC_ID=$(aws ec2 describe-addresses \
  --filters 'Name=tag:Name,Values=TechMarket-EIP-NAT-MAM' \
  --query 'Addresses[0].AllocationId' --output text)
if [[ -n "$ALLOC_ID" && "$ALLOC_ID" != "None" ]]; then
  aws ec2 release-address --allocation-id "$ALLOC_ID"
fi

# Security Groups: primero los que referencian a otros grupos
VPC_ID=$(aws ec2 describe-vpcs \
  --filters 'Name=tag:Name,Values=TechMarket-VPC-MAM' \
  --query 'Vpcs[0].VpcId' --output text)
if [[ -n "$VPC_ID" && "$VPC_ID" != "None" ]]; then
  SG_DB_ID=$(aws ec2 describe-security-groups --filters \
    "Name=vpc-id,Values=${VPC_ID}" 'Name=group-name,Values=TechMarket-SG-DB-MAM' \
    --query 'SecurityGroups[0].GroupId' --output text)
  SG_EFS_ID=$(aws ec2 describe-security-groups --filters \
    "Name=vpc-id,Values=${VPC_ID}" 'Name=group-name,Values=TechMarket-SG-EFS-MAM' \
    --query 'SecurityGroups[0].GroupId' --output text)
  SG_APP_ID=$(aws ec2 describe-security-groups --filters \
    "Name=vpc-id,Values=${VPC_ID}" 'Name=group-name,Values=TechMarket-SG-App-MAM' \
    --query 'SecurityGroups[0].GroupId' --output text)
  SG_ALB_ID=$(aws ec2 describe-security-groups --filters \
    "Name=vpc-id,Values=${VPC_ID}" 'Name=group-name,Values=TechMarket-SG-ALB-MAM' \
    --query 'SecurityGroups[0].GroupId' --output text)
  for SG_ID in "$SG_DB_ID" "$SG_EFS_ID" "$SG_APP_ID" "$SG_ALB_ID"; do
    if [[ -n "$SG_ID" && "$SG_ID" != "None" ]]; then
      aws ec2 delete-security-group --group-id "$SG_ID"
    fi
  done

  # Key Pair y archivo PEM local
  aws ec2 delete-key-pair --key-name techmarket-ec2-key-mam
  rm -f techmarket-ec2-key-mam.pem

  # IGW, subredes, tablas de rutas creadas y VPC
  IGW_ID=$(aws ec2 describe-internet-gateways \
    --filters "Name=attachment.vpc-id,Values=${VPC_ID}" \
      'Name=tag:Name,Values=TechMarket-IGW-MAM' \
    --query 'InternetGateways[0].InternetGatewayId' --output text)
  if [[ -n "$IGW_ID" && "$IGW_ID" != "None" ]]; then
    aws ec2 detach-internet-gateway --vpc-id "$VPC_ID" --internet-gateway-id "$IGW_ID"
    aws ec2 delete-internet-gateway --internet-gateway-id "$IGW_ID"
  fi
  SUBNET_IDS=$(aws ec2 describe-subnets \
    --filters "Name=vpc-id,Values=${VPC_ID}" \
    --query 'Subnets[].SubnetId' --output text)
  for SUBNET_ID in $SUBNET_IDS; do
    aws ec2 delete-subnet --subnet-id "$SUBNET_ID"
  done
  ROUTE_TABLE_IDS=$(aws ec2 describe-route-tables \
    --filters "Name=vpc-id,Values=${VPC_ID}" 'Name=association.main,Values=false' \
    --query 'RouteTables[].RouteTableId' --output text)
  for ROUTE_TABLE_ID in $ROUTE_TABLE_IDS; do
    aws ec2 delete-route-table --route-table-id "$ROUTE_TABLE_ID"
  done
  aws ec2 delete-vpc --vpc-id "$VPC_ID"
fi
```

La consola de AWS puede conservar el archivo PEM local aunque el Key Pair de EC2 se elimine: el último `rm` elimina ese archivo privado de la máquina que ejecuta la limpieza. Conserva previamente cualquier dato que necesites; RDS se elimina sin snapshot final y la limpieza borra todas las versiones del bucket.
