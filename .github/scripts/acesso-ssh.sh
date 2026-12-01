#!/usr/bin/env bash
# ==========================================================
# KubeShop - Acesso SSH temporário do runner do GitHub Actions
#
# O SSH da VM da aplicação só aceita os IPs de admin_cidrs. Como o
# IP do runner muda a cada execução, este script:
#
#   abrir   adiciona no security group da app uma regra SSH só para o
#           IP do runner (descrição "gha-temp-<id da execução>")
#   fechar  remove TODAS as regras temporárias do pipeline
#           (rodar sempre ao final do job, mesmo com falha)
#
# As regras são criadas pelo AWS CLI, fora do Terraform; o Terraform
# gerencia as próprias regras em recursos separados e não as remove.
#
# Uso: acesso-ssh.sh abrir|fechar   (requer terraform init e credenciais AWS)
# ==========================================================
set -euo pipefail

prefix="gha-temp-"

if ! sg_id="$(terraform -chdir=terraform output -raw app_security_group_id 2>/dev/null)" || [[ -z "${sg_id}" ]]; then
  if [[ "${1:-}" == "fechar" ]]; then
    # Após "desativar" o security group não existe mais: nada a fechar.
    echo "Security group da aplicação não encontrado no estado; nada a fechar."
    exit 0
  fi
  echo "Security group da aplicação não encontrado. O ambiente foi provisionado?" >&2
  exit 1
fi

fechar() {
  local ids
  ids="$(aws ec2 describe-security-group-rules \
    --filters "Name=group-id,Values=${sg_id}" \
    --query "SecurityGroupRules[?starts_with(Description || '', '${prefix}')].SecurityGroupRuleId" \
    --output text 2>/dev/null || true)"

  if [[ -z "${ids}" || "${ids}" == "None" ]]; then
    echo "Nenhuma regra temporária para remover."
    return 0
  fi

  # shellcheck disable=SC2086  # lista de IDs separada por espaço/tab
  aws ec2 revoke-security-group-ingress --group-id "${sg_id}" --security-group-rule-ids ${ids} > /dev/null
  echo "Regras temporárias de SSH removidas: $(wc -w <<< "${ids}" | tr -d ' ')."
}

case "${1:-}" in
  abrir)
    ip="$(curl -fsS --retry 3 https://api.ipify.org)"
    [[ "${ip}" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || { echo "IP do runner inválido: ${ip}" >&2; exit 1; }

    # Remove restos de execuções interrompidas antes de criar a nova regra.
    fechar > /dev/null

    aws ec2 authorize-security-group-ingress --group-id "${sg_id}" \
      --ip-permissions "IpProtocol=tcp,FromPort=22,ToPort=22,IpRanges=[{CidrIp=${ip}/32,Description=${prefix}${GITHUB_RUN_ID:-local}}]" \
      > /dev/null
    echo "SSH liberado temporariamente para o IP do runner (${ip}/32)."

    # Aguarda o SSH responder.
    host="$(terraform -chdir=terraform output -raw app_public_ip)"
    for _ in $(seq 1 30); do
      if timeout 5 bash -c "</dev/tcp/${host}/22" 2>/dev/null; then
        echo "SSH da VM da aplicação respondendo."
        exit 0
      fi
      sleep 5
    done
    echo "O SSH não respondeu a tempo." >&2
    exit 1
    ;;

  fechar)
    fechar
    ;;

  *)
    echo "uso: $0 abrir|fechar" >&2
    exit 2
    ;;
esac
