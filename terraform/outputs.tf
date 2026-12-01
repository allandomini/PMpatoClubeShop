# ==========================================================
# KubeShop - Saídas do Terraform
#
#   terraform output                     (resumo)
#   terraform output -raw ansible_inventory > ../ansible/inventory.local.ini
# ==========================================================

output "store_url" {
  description = "Endereço público da loja."
  value       = "http://${aws_eip.app.public_ip}"
}

output "app_public_ip" {
  description = "IP elástico (fixo) da VM da aplicação."
  value       = aws_eip.app.public_ip
}

output "app_private_ip" {
  description = "IP privado da VM da aplicação."
  value       = aws_instance.app.private_ip
}

output "db_private_ip" {
  description = "IP privado da VM do MongoDB (sem IP público)."
  value       = aws_instance.db.private_ip
}

output "ssh_app" {
  description = "Comando SSH para a VM da aplicação."
  value       = "ssh ubuntu@${aws_eip.app.public_ip}"
}

output "ssh_db" {
  description = "Comando SSH para a VM do banco, passando pela VM da aplicação."
  value       = "ssh -J ubuntu@${aws_eip.app.public_ip} ubuntu@${aws_instance.db.private_ip}"
}

output "app_security_group_id" {
  description = "Security group da aplicação (o pipeline abre nele, temporariamente, o SSH para o IP do runner)."
  value       = aws_security_group.app.id
}

output "mongo_device_path" {
  description = "Caminho estável do volume de dados dentro da VM do banco."
  value       = local.mongo_device_path
}

output "backup_bucket" {
  description = "Bucket S3 que recebe os dumps do MongoDB."
  value       = aws_s3_bucket.backups.bucket
}

output "inventory" {
  description = "Inventário dos recursos criados (critério ACE-02)."
  value = {
    ambiente = var.environment
    regiao   = var.region
    vms = {
      app = {
        nome       = var.instance_name
        tipo       = aws_instance.app.instance_type
        id         = aws_instance.app.id
        ip_publico = aws_eip.app.public_ip
        ip_privado = aws_instance.app.private_ip
      }
      db = {
        nome       = "${var.instance_name}-db"
        tipo       = aws_instance.db.instance_type
        id         = aws_instance.db.id
        ip_publico = "nenhum"
        ip_privado = aws_instance.db.private_ip
      }
    }
    volume_dados_gb = aws_ebs_volume.mongo_data.size
    vpc             = var.vpc_cidr
    bucket_backups  = aws_s3_bucket.backups.bucket
  }
}

output "ansible_inventory" {
  description = "Inventário pronto para o Ansible."
  value       = <<-EOT
    # Gerado por: terraform output -raw ansible_inventory
    [app]
    kubeshop-app ansible_host=${aws_eip.app.public_ip} private_ip=${aws_instance.app.private_ip}

    [db]
    kubeshop-db ansible_host=${aws_instance.db.private_ip} private_ip=${aws_instance.db.private_ip} mongo_device=${local.mongo_device_path} backup_bucket=${aws_s3_bucket.backups.bucket} aws_region=${var.region}

    [db:vars]
    ansible_ssh_common_args='-o ProxyCommand="ssh -o StrictHostKeyChecking=accept-new -W %h:%p -q ubuntu@${aws_eip.app.public_ip}"'

    [all:vars]
    ansible_user=ubuntu
    kubeshop_environment=${var.environment}
  EOT
}
