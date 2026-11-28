terraform {
  required_version = ">= 1.10.0"
  backend "s3" {
    use_lockfile = true
  }
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
  default_tags {
    tags = {
      Project = "TechMarket"
      Owner   = "MAM"
    }
  }
}

locals {
  suffix = upper(var.resource_suffix)
  azs    = var.availability_zones
  name   = "TechMarket"
}

data "aws_ami" "amazon_linux" {
  most_recent = true
  owners      = ["amazon"]
  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }
  filter {
    name   = "architecture"
    values = ["x86_64"]
  }
  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

data "aws_ami" "windows" {
  most_recent = true
  owners      = ["amazon"]
  filter {
    name   = "name"
    values = ["Windows_Server-2022-English-Full-Base-*"]
  }
  filter {
    name   = "architecture"
    values = ["x86_64"]
  }
  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "${local.name}-VPC-${local.suffix}" }
}

resource "aws_subnet" "public" {
  count                   = 2
  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.public_subnet_cidrs[count.index]
  availability_zone       = local.azs[count.index]
  map_public_ip_on_launch = true
  tags = {
    Name = "${local.name}-Subnet-Public${count.index + 1}-${local.suffix}"
    Tier = "public"
  }
}

resource "aws_subnet" "private" {
  count             = 2
  vpc_id            = aws_vpc.main.id
  cidr_block        = var.private_subnet_cidrs[count.index]
  availability_zone = local.azs[count.index]
  tags = {
    Name = "${local.name}-Subnet-Private${count.index + 1}-${local.suffix}"
    Tier = "private"
  }
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${local.name}-IGW-${local.suffix}" }
}

resource "aws_eip" "nat" {
  domain = "vpc"
  tags   = { Name = "${local.name}-EIP-NAT-${local.suffix}" }
}

resource "aws_nat_gateway" "main" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.public[0].id
  depends_on    = [aws_internet_gateway.main]
  tags          = { Name = "${local.name}-NAT-GW-${local.suffix}" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }
  tags = { Name = "${local.name}-RT-Public-${local.suffix}" }
}

resource "aws_route_table_association" "public" {
  count          = 2
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.main.id
  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.main.id
  }
  tags = { Name = "${local.name}-RT-Private-${local.suffix}" }
}

resource "aws_route_table_association" "private" {
  count          = 2
  subnet_id      = aws_subnet.private[count.index].id
  route_table_id = aws_route_table.private.id
}

resource "aws_security_group" "alb" {
  name        = "${local.name}-SG-ALB-${local.suffix}"
  description = "Entrada HTTP publica para el ALB"
  vpc_id      = aws_vpc.main.id
  ingress {
    description = "HTTP publico"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
  tags = { Name = "${local.name}-SG-ALB-${local.suffix}" }
}

resource "aws_security_group" "app" {
  name        = "${local.name}-SG-App-${local.suffix}"
  description = "Entrada de aplicacion solo desde el ALB y administracion opcional"
  vpc_id      = aws_vpc.main.id
  ingress {
    description     = "HTTP desde ALB"
    from_port       = 80
    to_port         = 80
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id]
  }
  ingress {
    description     = "Puerto alternativo de aplicacion desde ALB"
    from_port       = 8080
    to_port         = 8080
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id]
  }
  dynamic "ingress" {
    for_each = var.management_cidr == "" ? [] : [var.management_cidr]
    content {
      description = "SSH limitado a CIDR administrativo"
      from_port   = 22
      to_port     = 22
      protocol    = "tcp"
      cidr_blocks = [ingress.value]
    }
  }
  dynamic "ingress" {
    for_each = var.management_cidr == "" ? [] : [var.management_cidr]
    content {
      description = "RDP limitado a CIDR administrativo"
      from_port   = 3389
      to_port     = 3389
      protocol    = "tcp"
      cidr_blocks = [ingress.value]
    }
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
  tags = { Name = "${local.name}-SG-App-${local.suffix}" }
}

resource "aws_security_group" "db" {
  name        = "${local.name}-SG-DB-${local.suffix}"
  description = "MySQL accesible solo desde las instancias de aplicacion"
  vpc_id      = aws_vpc.main.id
  ingress {
    description     = "MySQL desde App"
    from_port       = 3306
    to_port         = 3306
    protocol        = "tcp"
    security_groups = [aws_security_group.app.id]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
  tags = { Name = "${local.name}-SG-DB-${local.suffix}" }
}

resource "aws_security_group" "efs" {
  name        = "${local.name}-SG-EFS-${local.suffix}"
  description = "NFS desde el grupo de aplicaciones"
  vpc_id      = aws_vpc.main.id
  ingress {
    description     = "NFS desde App"
    from_port       = 2049
    to_port         = 2049
    protocol        = "tcp"
    security_groups = [aws_security_group.app.id]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
  tags = { Name = "${local.name}-SG-EFS-${local.suffix}" }
}

resource "aws_ebs_volume" "data" {
  availability_zone = local.azs[0]
  size              = 10
  type              = "gp3"
  encrypted         = true
  tags              = { Name = "${local.name}-EBS-Data-${local.suffix}" }
}

resource "aws_ebs_snapshot" "data" {
  volume_id   = aws_ebs_volume.data.id
  description = "Snapshot inicial de datos TechMarket"
  tags        = { Name = "${local.name}-EBS-Snapshot-${local.suffix}" }
}

resource "aws_efs_file_system" "shared" {
  encrypted        = true
  performance_mode = "generalPurpose"
  throughput_mode  = "bursting"
  tags             = { Name = "${local.name}-EFS-Shared-${local.suffix}" }
}

resource "aws_efs_mount_target" "private" {
  count           = 2
  file_system_id  = aws_efs_file_system.shared.id
  subnet_id       = aws_subnet.private[count.index].id
  security_groups = [aws_security_group.efs.id]
}

resource "aws_s3_bucket" "assets" {
  bucket        = var.s3_bucket_name
  force_destroy = true
  tags          = { Name = var.s3_bucket_name }
}

resource "aws_s3_bucket_versioning" "assets" {
  bucket = aws_s3_bucket.assets.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "assets" {
  bucket = aws_s3_bucket.assets.id
  rule {
    id     = "MoverGlacierLuego30Dias"
    status = "Enabled"
    filter {}
    transition {
      days          = 30
      storage_class = "GLACIER"
    }
  }
}

resource "aws_db_subnet_group" "mysql" {
  name        = "techmarket-db-subnet-group-${var.resource_suffix}"
  subnet_ids  = aws_subnet.private[*].id
  description = "Subnet group privado para RDS TechMarket"
  tags        = { Name = "techmarket-db-subnet-group-${var.resource_suffix}" }
}

resource "aws_db_instance" "mysql" {
  identifier                 = "techmarket-db-prod-${var.resource_suffix}"
  allocated_storage          = 20
  storage_type               = "gp2"
  storage_encrypted          = true
  engine                     = "mysql"
  engine_version             = "8.0"
  instance_class             = "db.t3.micro"
  username                   = "admin_techmarket"
  password                   = var.db_password
  db_subnet_group_name       = aws_db_subnet_group.mysql.name
  vpc_security_group_ids     = [aws_security_group.db.id]
  multi_az                   = true
  backup_retention_period    = 7
  publicly_accessible        = false
  skip_final_snapshot        = true
  deletion_protection        = false
  apply_immediately          = true
  auto_minor_version_upgrade = true
  tags                       = { Name = "${local.name}-RDS-MySQL-${local.suffix}" }
}

resource "aws_key_pair" "app" {
  key_name   = "techmarket-ec2-key-${var.resource_suffix}"
  public_key = var.ec2_public_key
  tags       = { Name = "techmarket-ec2-key-${var.resource_suffix}" }
}

resource "aws_instance" "linux" {
  ami                         = data.aws_ami.amazon_linux.id
  instance_type               = var.instance_type
  key_name                    = aws_key_pair.app.key_name
  subnet_id                   = aws_subnet.public[0].id
  vpc_security_group_ids      = [aws_security_group.app.id]
  iam_instance_profile        = "LabInstanceProfile"
  associate_public_ip_address = true
  user_data                   = file("${path.module}/user_data.sh")
  user_data_replace_on_change = true
  tags                        = { Name = "${local.name}-EC2-Linux-${local.suffix}" }
}

resource "aws_instance" "windows" {
  ami                         = data.aws_ami.windows.id
  instance_type               = var.instance_type
  key_name                    = aws_key_pair.app.key_name
  subnet_id                   = aws_subnet.public[0].id
  vpc_security_group_ids      = [aws_security_group.app.id]
  iam_instance_profile        = "LabInstanceProfile"
  associate_public_ip_address = true
  tags                        = { Name = "${local.name}-EC2-Win-${local.suffix}" }
}

resource "aws_lb_target_group" "app" {
  name        = "tg-techmarket-app-${var.resource_suffix}"
  port        = 80
  protocol    = "HTTP"
  vpc_id      = aws_vpc.main.id
  target_type = "instance"
  health_check {
    path                = "/"
    protocol            = "HTTP"
    matcher             = "200-399"
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }
  tags = { Name = "tg-techmarket-app-${var.resource_suffix}" }
}

resource "aws_lb" "app" {
  name               = "alb-techmarket-${var.resource_suffix}"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = aws_subnet.public[*].id
  tags               = { Name = "alb-techmarket-${var.resource_suffix}" }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.app.arn
  port              = 80
  protocol          = "HTTP"
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }
}

resource "aws_launch_template" "app" {
  name                   = "lt-techmarket-${var.resource_suffix}"
  image_id               = data.aws_ami.amazon_linux.id
  instance_type          = var.instance_type
  key_name               = aws_key_pair.app.key_name
  vpc_security_group_ids = [aws_security_group.app.id]
  user_data              = filebase64("${path.module}/user_data.sh")
  iam_instance_profile {
    name = "LabInstanceProfile"
  }
  tag_specifications {
    resource_type = "instance"
    tags          = { Name = "TechMarket-ASG-${local.suffix}" }
  }
  tag_specifications {
    resource_type = "volume"
    tags          = { Name = "TechMarket-ASG-Volume-${local.suffix}" }
  }
  update_default_version = true
  tags                   = { Name = "lt-techmarket-${var.resource_suffix}" }
}

resource "aws_autoscaling_group" "app" {
  name                      = "asg-techmarket-${var.resource_suffix}"
  min_size                  = 2
  max_size                  = 4
  desired_capacity          = 2
  vpc_zone_identifier       = aws_subnet.private[*].id
  target_group_arns         = [aws_lb_target_group.app.arn]
  health_check_type         = "ELB"
  health_check_grace_period = 300
  launch_template {
    id      = aws_launch_template.app.id
    version = "$Latest"
  }
  depends_on = [aws_lb_listener.http]
  tag {
    key                 = "Name"
    value               = "TechMarket-ASG-${local.suffix}"
    propagate_at_launch = true
  }
}

resource "aws_autoscaling_policy" "cpu" {
  name                   = "TargetTracking-CPU70"
  policy_type            = "TargetTrackingScaling"
  autoscaling_group_name = aws_autoscaling_group.app.name
  target_tracking_configuration {
    target_value = 70
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }
  }
}
