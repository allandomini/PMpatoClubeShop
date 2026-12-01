# ==========================================================
# KubeShop - Infraestrutura na AWS
#
#   Internet
#      │  80/443 (todos)   22 (somente admin_cidrs)
#      ▼
#   ┌──────────── VPC 10.20.0.0/16 ─────────────────────────┐
#   │  Sub-rede pública 10.20.1.0/24                         │
#   │   EC2 app (Nginx + React + API) .10 + IP elástico      │
#   │      │ 27017 e 22 (somente a partir do SG da app)      │
#   │      ▼                                                 │
#   │  Sub-rede privada 10.20.2.0/24 (sem IP público)        │
#   │   EC2 db (MongoDB) .10 + volume EBS de dados           │
#   │      │ saída pelo NAT Gateway (atualizações, imagens)  │
#   └──────┼─────────────────────────────────────────────────┘
#          ▼
#   S3: bucket de backups (dumps diários do MongoDB)
#
# Atende: REQ-01 (2 VMs), REQ-02/03 (banco isolado na rede privada),
# REQ-04 (SSH restrito), REQ-05 (volume de dados separado da VM).
#
# As regras dos security groups são recursos separados para o Terraform
# não apagar as regras temporárias de SSH que o pipeline cria para o IP
# do runner.
# ==========================================================

locals {
  name = "${var.project_name}-${var.environment}"

  app_private_ip = cidrhost(var.public_subnet_cidr, 10)
  db_private_ip  = cidrhost(var.private_subnet_cidr, 10)

  az = data.aws_availability_zones.available.names[0]

  # Nitro: o volume aparece como NVMe; este link é estável e não depende
  # da ordem dos discos.
  mongo_device_path = "/dev/disk/by-id/nvme-Amazon_Elastic_Block_Store_${replace(aws_ebs_volume.mongo_data.id, "-", "")}"
}

data "aws_availability_zones" "available" {
  state = "available"
}

# Ubuntu 24.04 LTS oficial da Canonical.
data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# ----------------------------------------------------------
# Rede
# ----------------------------------------------------------

# Flow logs exigem um papel no IAM, que o AWS Academy não permite criar.
#trivy:ignore:AVD-AWS-0178
resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "${local.name}-vpc" }
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${local.name}-igw" }
}

resource "aws_subnet" "public" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = var.public_subnet_cidr
  availability_zone = local.az
  tags              = { Name = "${local.name}-subnet-app" }
}

resource "aws_subnet" "private" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = var.private_subnet_cidr
  availability_zone = local.az
  tags              = { Name = "${local.name}-subnet-db" }
}

# Saída para a internet da sub-rede privada, sem permitir entrada.
resource "aws_eip" "nat" {
  domain = "vpc"
  tags   = { Name = "${local.name}-nat-ip" }
}

resource "aws_nat_gateway" "main" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.public.id
  tags          = { Name = "${local.name}-nat" }

  depends_on = [aws_internet_gateway.main]
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${local.name}-rt-publica" }

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }
}

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${local.name}-rt-privada" }

  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.main.id
  }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table_association" "private" {
  subnet_id      = aws_subnet.private.id
  route_table_id = aws_route_table.private.id
}

# ----------------------------------------------------------
# Regras de acesso (security groups)
# ----------------------------------------------------------

resource "aws_security_group" "app" {
  name        = "${local.name}-sg-app"
  description = "VM da aplicacao: loja publica e SSH restrito"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-sg-app" }
}

resource "aws_security_group" "db" {
  name        = "${local.name}-sg-db"
  description = "VM do MongoDB: acesso so a partir da VM da aplicacao"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-sg-db" }
}

# Loja: HTTP e HTTPS abertos ao público (intencional: é a vitrine).
#trivy:ignore:AVD-AWS-0107
resource "aws_vpc_security_group_ingress_rule" "app_web" {
  for_each = toset(["80", "443"])

  security_group_id = aws_security_group.app.id
  description       = "Loja KubeShop (porta ${each.key})"
  ip_protocol       = "tcp"
  from_port         = tonumber(each.key)
  to_port           = tonumber(each.key)
  cidr_ipv4         = "0.0.0.0/0"
}

# SSH administrativo somente a partir das redes autorizadas.
resource "aws_vpc_security_group_ingress_rule" "app_ssh" {
  for_each = toset(var.admin_cidrs)

  security_group_id = aws_security_group.app.id
  description       = "SSH administrativo"
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
  cidr_ipv4         = each.key
}

# Saída livre (atualizações, imagens). Intencional para VMs de aplicação.
#trivy:ignore:AVD-AWS-0104
resource "aws_vpc_security_group_egress_rule" "app_all" {
  security_group_id = aws_security_group.app.id
  description       = "Saida para a internet"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# MongoDB: aceita conexões SOMENTE do security group da aplicação (REQ-03).
resource "aws_vpc_security_group_ingress_rule" "db_mongo" {
  security_group_id            = aws_security_group.db.id
  description                  = "MongoDB a partir da VM da aplicacao"
  ip_protocol                  = "tcp"
  from_port                    = 27017
  to_port                      = 27017
  referenced_security_group_id = aws_security_group.app.id
}

# SSH do banco somente passando pela VM da aplicação (ProxyCommand).
resource "aws_vpc_security_group_ingress_rule" "db_ssh" {
  security_group_id            = aws_security_group.db.id
  description                  = "SSH administrativo via VM da aplicacao"
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
  referenced_security_group_id = aws_security_group.app.id
}

#trivy:ignore:AVD-AWS-0104
resource "aws_vpc_security_group_egress_rule" "db_all" {
  security_group_id = aws_security_group.db.id
  description       = "Saida pelo NAT Gateway"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# ----------------------------------------------------------
# Máquinas virtuais
# ----------------------------------------------------------

resource "aws_key_pair" "admin" {
  key_name   = "${local.name}-admin"
  public_key = var.ssh_public_key
}

resource "aws_instance" "app" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.public.id
  private_ip             = local.app_private_ip
  vpc_security_group_ids = [aws_security_group.app.id]
  key_name               = aws_key_pair.admin.key_name

  # IMDSv2 obrigatório; limite 2 permite containers consultarem o metadata.
  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = var.root_volume_gb
    encrypted   = true
  }

  tags = { Name = var.instance_name, funcao = "aplicacao" }

  lifecycle {
    # Novas AMIs do Ubuntu não devem recriar a VM sozinhas.
    ignore_changes = [ami]
  }
}

# IP público fixo: não muda quando a VM para e liga (troca de instance_type).
resource "aws_eip" "app" {
  domain   = "vpc"
  instance = aws_instance.app.id
  tags     = { Name = "${local.name}-app-ip" }

  depends_on = [aws_internet_gateway.main]
}

resource "aws_instance" "db" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.db_instance_type
  subnet_id              = aws_subnet.private.id
  private_ip             = local.db_private_ip
  vpc_security_group_ids = [aws_security_group.db.id]
  key_name               = aws_key_pair.admin.key_name
  iam_instance_profile   = var.instance_profile_name != "" ? var.instance_profile_name : null

  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = var.root_volume_gb
    encrypted   = true
  }

  tags = { Name = "${var.instance_name}-db", funcao = "banco" }

  lifecycle {
    ignore_changes = [ami]
  }

  # A saída para a internet (apt, imagens do Docker) depende do NAT.
  depends_on = [aws_route_table_association.private, aws_nat_gateway.main]
}

# ----------------------------------------------------------
# Armazenamento persistente do MongoDB
# ----------------------------------------------------------

# Volume separado da VM: os dados sobrevivem à troca ou recriação da VM
# do banco (alteração de infraestrutura que preserva dados).
# Criptografado com a chave gerenciada pela AWS; chave própria (KMS) custa
# à parte e costuma ser bloqueada no AWS Academy.
#trivy:ignore:AVD-AWS-0027
resource "aws_ebs_volume" "mongo_data" {
  availability_zone = local.az
  size              = var.data_volume_gb
  type              = "gp3"
  encrypted         = true
  tags              = { Name = "${local.name}-mongo-data" }

  lifecycle {
    # Impede a remoção acidental dos dados. A desativação completa
    # exige remover esta linha conscientemente (veja o README).
    prevent_destroy = true
  }
}

resource "aws_volume_attachment" "mongo_data" {
  device_name = "/dev/sdf"
  volume_id   = aws_ebs_volume.mongo_data.id
  instance_id = aws_instance.db.id
}

# ----------------------------------------------------------
# Backups lógicos (mongodump) no S3
# ----------------------------------------------------------

# Logs de acesso e réplica entre regiões ficam de fora por custo e escopo.
#trivy:ignore:AVD-AWS-0089
resource "aws_s3_bucket" "backups" {
  bucket = "${var.backup_bucket_prefix}-${var.environment}"

  lifecycle {
    # Os dumps são a cópia externa dos dados: não podem sumir por engano.
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_public_access_block" "backups" {
  bucket                  = aws_s3_bucket.backups.id
  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "backups" {
  bucket = aws_s3_bucket.backups.id
  versioning_configuration {
    status = "Enabled"
  }
}

# SSE-S3 (AES-256 com chave da AWS); KMS próprio fica de fora pelo mesmo motivo do EBS.
#trivy:ignore:AVD-AWS-0132
resource "aws_s3_bucket_server_side_encryption_configuration" "backups" {
  bucket = aws_s3_bucket.backups.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "backups" {
  bucket = aws_s3_bucket.backups.id

  rule {
    id     = "retencao-dos-dumps"
    status = "Enabled"
    filter {}

    expiration {
      days = var.backup_retention_days
    }

    noncurrent_version_expiration {
      noncurrent_days = 7
    }
  }
}

# Nega qualquer acesso sem TLS ao bucket.
resource "aws_s3_bucket_policy" "backups" {
  bucket = aws_s3_bucket.backups.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "SomenteHTTPS"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = [aws_s3_bucket.backups.arn, "${aws_s3_bucket.backups.arn}/*"]
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
    }]
  })

  depends_on = [aws_s3_bucket_public_access_block.backups]
}
