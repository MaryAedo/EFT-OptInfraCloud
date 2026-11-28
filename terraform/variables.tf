variable "aws_region" {
  description = "Región AWS de despliegue."
  type        = string
  default     = "us-east-1"
}

variable "resource_suffix" {
  description = "Sufijo identificador para los recursos."
  type        = string
  default     = "mam"
}

variable "vpc_cidr" {
  description = "Bloque CIDR de la VPC."
  type        = string
  default     = "10.0.0.0/16"
}

variable "public_subnet_cidrs" {
  description = "CIDR de las subredes públicas (AZ 1a y 1b)."
  type        = list(string)
  default     = ["10.0.1.0/24", "10.0.2.0/24"]
  validation {
    condition     = length(var.public_subnet_cidrs) == 2
    error_message = "Se requieren exactamente dos CIDR para las subredes públicas."
  }
}

variable "private_subnet_cidrs" {
  description = "CIDR de las subredes privadas (AZ 1a y 1b)."
  type        = list(string)
  default     = ["10.0.3.0/24", "10.0.4.0/24"]
  validation {
    condition     = length(var.private_subnet_cidrs) == 2
    error_message = "Se requieren exactamente dos CIDR para las subredes privadas."
  }
}

variable "availability_zones" {
  description = "Zonas de disponibilidad para la topología de dos AZ."
  type        = list(string)
  default     = ["us-east-1a", "us-east-1b"]
  validation {
    condition     = length(var.availability_zones) == 2
    error_message = "Se requieren exactamente dos zonas de disponibilidad."
  }
}

variable "management_cidr" {
  description = "CIDR de administración autorizado para SSH/RDP; vacío los deshabilita."
  type        = string
  default     = ""
  validation {
    condition     = var.management_cidr == "" || can(cidrnetmask(var.management_cidr))
    error_message = "management_cidr debe ser un CIDR válido o estar vacío."
  }
}

variable "db_password" {
  description = "Contraseña maestra de RDS. También puede establecerse con TF_VAR_db_password."
  type        = string
  sensitive   = true
  nullable    = false
  validation {
    condition     = length(var.db_password) >= 12
    error_message = "La contraseña de RDS debe tener al menos 12 caracteres."
  }
}

variable "s3_bucket_name" {
  description = "Nombre globalmente único del bucket de assets."
  type        = string
  default     = "techmarket-catalog-assets-mam"
}

variable "ec2_public_key" {
  description = "Clave pública SSH OpenSSH; nunca se debe proporcionar la clave privada."
  type        = string
  sensitive   = true
}

variable "instance_type" {
  description = "Tipo de instancia de las instancias de prueba y del ASG."
  type        = string
  default     = "t2.micro"
}
