# ==========================================================
# KubeShop - Provedor AWS
#
# Credenciais nunca ficam no repositório. O provedor lê as variáveis
# de ambiente padrão da AWS:
#   AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY, AWS_SESSION_TOKEN
# No AWS Academy (Learner Lab) as três ficam em "AWS Details" e expiram
# a cada sessão; no pipeline elas vêm dos segredos do GitHub.
# ==========================================================

terraform {
  required_version = ">= 1.12.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      projeto        = var.project_name
      ambiente       = var.environment
      gerenciado_por = "terraform"
    }
  }
}
