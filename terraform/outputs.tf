output "alb_dns_name" {
  description = "Nombre DNS público del Application Load Balancer."
  value       = aws_lb.app.dns_name
}

output "rds_endpoint" {
  description = "Endpoint de conexión de RDS."
  value       = aws_db_instance.mysql.address
}

output "s3_bucket_name" {
  description = "Bucket de assets del catálogo."
  value       = aws_s3_bucket.assets.bucket
}

output "vpc_id" {
  description = "Identificador de la VPC."
  value       = aws_vpc.main.id
}

output "ec2_public_ips" {
  description = "Direcciones públicas de las instancias de prueba."
  value       = [aws_instance.linux.public_ip, aws_instance.windows.public_ip]
}
