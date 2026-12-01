# ==========================================================
# KubeShop - Variáveis do Terraform
#
# As quatro primeiras são os parâmetros do pipeline exigidos pelo
# enunciado (environment, instance_name, instance_type). Valores da
# conta ficam em terraform.tfvars (ignorado pelo Git).
# ==========================================================

# ----------------------------------------------------------
# Parâmetros do pipeline
# ----------------------------------------------------------

variable "environment" {
  description = "Ambiente de destino. Define nomes, tags e o arquivo de estado (um estado por ambiente)."
  type        = string
  default     = "prod"

  validation {
    condition     = contains(["dev", "homolog", "prod"], var.environment)
    error_message = "Use dev, homolog ou prod."
  }
}

variable "instance_name" {
  description = "Nome da VM da aplicação (a do banco recebe o sufixo -db). É só uma tag: trocar não recria a VM."
  type        = string
  default     = "vm-kubeshop"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,40}[a-z0-9]$", var.instance_name))
    error_message = "Use de 3 a 42 caracteres: letras minúsculas, números e hífen, começando por letra."
  }
}

variable "instance_type" {
  description = "Tipo da VM da aplicação. Trocar o tipo para e liga a mesma VM (atualização no lugar, sem recriar); o IP elástico continua o mesmo."
  type        = string
  default     = "t3.micro"

  validation {
    condition     = can(regex("^[a-z][a-z0-9]*\\.[a-z0-9]+$", var.instance_type))
    error_message = "Informe um tipo de instância EC2, como t3.micro ou t3.small."
  }
}

# ----------------------------------------------------------
# Conta e localização
# ----------------------------------------------------------

variable "region" {
  description = "Região AWS. O AWS Academy (Learner Lab) permite us-east-1 e us-west-2."
  type        = string
  default     = "us-east-1"
}

variable "instance_profile_name" {
  description = "Perfil de instância da VM do banco (permite enviar backups ao S3 sem chaves). No AWS Academy já existe 'LabInstanceProfile'; vazio = nenhum."
  type        = string
  default     = "LabInstanceProfile"
}

# ----------------------------------------------------------
# Acesso administrativo
# ----------------------------------------------------------

variable "ssh_public_key" {
  description = "Chave SSH pública (conteúdo) autorizada no usuário 'ubuntu' das VMs."
  type        = string
}

variable "admin_cidrs" {
  description = "Redes autorizadas a acessar o SSH da VM da aplicação (ex.: [\"203.0.113.10/32\"]). Nunca 0.0.0.0/0."
  type        = list(string)

  validation {
    condition     = length(var.admin_cidrs) > 0 && !contains(var.admin_cidrs, "0.0.0.0/0")
    error_message = "Informe ao menos um CIDR administrativo e não use 0.0.0.0/0."
  }

  validation {
    condition     = alltrue([for cidr in var.admin_cidrs : can(cidrhost(cidr, 0))])
    error_message = "Cada item de admin_cidrs deve ser um CIDR válido, como 203.0.113.10/32."
  }
}

# ----------------------------------------------------------
# Rede e dimensionamento
# ----------------------------------------------------------

variable "vpc_cidr" {
  description = "Faixa de endereços da VPC."
  type        = string
  default     = "10.20.0.0/16"
}

variable "public_subnet_cidr" {
  description = "Sub-rede pública da VM da aplicação."
  type        = string
  default     = "10.20.1.0/24"
}

variable "private_subnet_cidr" {
  description = "Sub-rede privada da VM do MongoDB (sem IP público)."
  type        = string
  default     = "10.20.2.0/24"
}

variable "db_instance_type" {
  description = "Tipo da VM do MongoDB. t3.small (2 GB) dá folga ao cache do MongoDB."
  type        = string
  default     = "t3.small"

  # O caminho estável do volume (/dev/disk/by-id/nvme-...) só existe em
  # instâncias Nitro; t1/t2/m1-m3/c1/c3 usam outro nome de dispositivo.
  validation {
    condition     = !can(regex("^(t1|t2|m1|m2|m3|c1|c3|r3|i2)\\.", var.db_instance_type))
    error_message = "Use um tipo Nitro (ex.: t3.small, t3a.small, m5.large)."
  }
}

variable "root_volume_gb" {
  description = "Disco de sistema de cada VM (gp3)."
  type        = number
  default     = 20
}

variable "data_volume_gb" {
  description = "Volume EBS dedicado aos dados do MongoDB (gp3, criptografado)."
  type        = number
  default     = 20
}

# ----------------------------------------------------------
# Backups
# ----------------------------------------------------------

variable "backup_bucket_prefix" {
  description = "Prefixo do bucket S3 dos dumps; o nome final é <prefixo>-<ambiente> e precisa ser único em toda a AWS."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{1,50}[a-z0-9]$", var.backup_bucket_prefix))
    error_message = "Use de 3 a 52 caracteres: letras minúsculas, números e hífen."
  }
}

variable "backup_retention_days" {
  description = "Dias que os dumps ficam no S3 antes de serem apagados automaticamente."
  type        = number
  default     = 30
}

variable "project_name" {
  description = "Prefixo dos nomes dos recursos."
  type        = string
  default     = "kubeshop"
}
