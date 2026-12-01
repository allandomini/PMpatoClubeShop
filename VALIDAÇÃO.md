# Relatório de validação — KubeShop (AWS)

**Data:** 01/12/2026 · **Branch:** `fix/backend-config` · **Integrantes:** Allan Marcos Cardoso Garcia (RA 505614) e Thiago Andre Simonetti (RA 504567)

Este relatório reúne as evidências dos critérios do PM-04. Ele separa o que **foi executado** (com saídas reais) do que **depende da conta AWS** (AWS Academy Learner Lab) e ainda precisa ser rodado pelo pipeline.

> Regra: toda evidência é a saída real de um comando ou registro de pipeline. Nenhuma contém senhas, chaves ou tokens.

---

## 1. Cenários do enunciado — Terraform (execução real contra emulador da AWS)

O Terraform do repositório foi executado com `terraform apply` de verdade contra o **Moto** (emulador de código aberto da API da AWS). Um arquivo de *override* do Terraform, só na cópia de teste, aponta o provedor para o emulador, usa estado local e troca o filtro da AMI (o emulador só tem AMIs antigas). O código de produção não muda.

| Cenário | Parâmetros | Resultado |
|---|---|---|
| 1. Criação inicial | `environment=prod`, `instance_name=vm-pm04`, `instance_type=t3.micro` | `Apply complete! Resources: 31 added, 0 changed, 0 destroyed.` App `vm-pm04` t3.micro com IP; banco `vm-pm04-db` **sem IP público**; bucket `…-prod`; volume de 20 GB |
| 2. Atualização | `instance_type=t3.small`, `instance_name=vm-pm04-v2` | Plano: `~ instance_type = "t3.micro" -> "t3.small"`, `~ Name`; **`0 to add, 5 to change, 0 to destroy`**. Depois do apply a EC2 tem o **mesmo ID** (`i-f1b9e655379090533`): atualizada no lugar, sem recriar |
| 3. Reexecução | mesmos do cenário 2 | `0 to add, 4 to change, 0 to destroy` — as 4 diferenças são limitações conhecidas do emulador: ele perde `vpc_security_group_ids` das instâncias depois de parar/ligar e devolve o ID do SG referenciado com o número da conta (`123456789012/sg-…`). Nenhuma vem da configuração; na AWS real o esperado é `No changes` (a confirmar no Learner Lab) |

## 2. Cenários do enunciado — Ansible (execução real, playbooks sem alteração)

Laboratório local que imita as duas EC2: dois containers **Ubuntu 24.04 com systemd e Docker**, rede `10.20.0.0/16` com os mesmos IPs privados (10.20.1.10 e 10.20.2.10), um disco de bloco para o MongoDB e um registro com as imagens `kubeshop-api`/`kubeshop-web` nas tags `1.0.0` e `1.0.1`. O `site.yml` completo roda como no pipeline (`-e @parametros.json`). Diferenças só do laboratório: conexão por Docker em vez de SSH, usuário `root` em vez de `ubuntu`+`sudo`, registro em HTTP e *snapshotter* do containerd desligado.

| Cenário | Parâmetros | PLAY RECAP | Verificação |
|---|---|---|---|
| 1. Criação do zero | `docker_tag=1.0.0`, `update_os=false`, `extra_packages=htop`, `environment=dev` | app `ok=28 changed=14 failed=0`; db `ok=38 changed=24 failed=0` | `/api/info` → `1.0.0`; smoke test passou; pedido criado; porta 27017 fechada pelo IP público; app alcança o banco pela rede privada |
| 2. Atualização | `docker_tag=1.0.1`, `update_os=true`, `extra_packages=htop,tree` | app `ok=27 changed=4 failed=0`; db `ok=34 changed=2 failed=0` | `/api/info` → `1.0.1`; containers em `kubeshop-api:1.0.1` e `kubeshop-web:1.0.1`; `tree` instalado; **pedido preservado** |
| 3. Reexecução | mesmos do cenário 2 | app `changed=0`; db `changed=0` | idempotente |

Esse laboratório encontrou um defeito real, já corrigido: a limpeza de versões antigas da aplicação falhava quando não havia versão para apagar (`grep` sem resultado + `pipefail`), o que quebraria a primeira implantação na AWS.

## 3. Backup e restauração no S3 (na VM configurada pelo Ansible)

Os scripts instalados pelo role `backup` na VM do banco do laboratório, contra um S3 emulado (Moto), usando o AWS CLI em container como na EC2:

| Passo | Resultado |
|---|---|
| Backup com envio ao S3 | `BACKUP_OK … enviado=sim`; objeto `kubeshop-db/kubeshop-<data>.archive.gz` no bucket |
| Listar o bucket | `kubeshop-restore --list-bucket` mostra o dump |
| Desastre: apagar pedidos e dumps locais | 0 pedidos |
| Restaurar do S3 | `RESTORE_OK … documentos=1`; a API da loja volta a mostrar o pedido |
| Agendamento | `kubeshop-backup.timer` ativo (03:00 de Brasília) |

As proteções dos scripts (recusa sem `--yes`, recusa de nome malicioso, backup de segurança antes de restaurar, retenção de 7 dias) foram testadas nas rodadas anteriores e não mudaram com a troca para o S3.

## 4. Aplicação e execução local

| Verificação | Resultado |
|---|---|
| Testes unitários | backend 9/9, frontend 8/8 |
| Stack local (`node roteiros/setup.mjs`) | MongoDB, API e Nginx saudáveis |
| Smoke test e navegador (Playwright) | passam; pedido continua no histórico após recarregar |
| GitHub Actions — **Infra - validar** | 3 execuções com sucesso no repositório |

## 5. Validação estática

| Ferramenta | Resultado |
|---|---|
| `terraform fmt -check` / `validate` (Terraform 1.17.2, `hashicorp/aws` 6.74.0) | OK |
| `trivy config` (todas as severidades) | 0 achados não tratados; os aceitos estão anotados no código |
| `ansible-playbook --syntax-check` / `ansible-lint --profile production` | OK, 0 falhas |
| `actionlint` (4 workflows) / `shellcheck` | OK |
| AWS CLI 2.43.1: flags usados no `acesso-ssh.sh` | existem |

## 6. Pendente: execução no AWS Academy

| Item | Como gerar a evidência |
|---|---|
| Cenários 1–3 na nuvem | **Infra - operar → `provisionar`** três vezes, com os parâmetros da tabela do README; guardar o link de cada execução |
| Publicação das imagens | **Imagens - publicar** com `1.0.0` e `1.0.1` |
| Backup automático e restauração na nuvem | **Infra - backup** (`backup`, `restaurar`) |
| Desativação | **Infra - operar → `desativar`** depois da apresentação |
