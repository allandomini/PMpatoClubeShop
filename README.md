# KubeShop

Loja fictícia da Zibiska Korp: frontend React servido pelo Nginx, API Node.js/Express e MongoDB autenticado. Este repositório reúne a aplicação, a execução local com Docker Compose e a infraestrutura na **AWS**, com **Terraform** para criar os recursos, **Ansible** para configurar e manter as VMs e **GitHub Actions** como pipeline, parametrizado como pede o enunciado do PM-04.

> Os pedidos são fictícios: não há login de clientes nem pagamento real.

## Sumário

1. [Arquitetura](#arquitetura)
2. [Parâmetros do pipeline](#parâmetros-do-pipeline)
3. [Estrutura do repositório](#estrutura-do-repositório)
4. [Execução local](#execução-local)
5. [Configuração inicial (AWS Academy + GitHub)](#configuração-inicial-aws-academy--github)
6. [Pipelines](#pipelines)
7. [Cenários de teste do enunciado](#cenários-de-teste-do-enunciado)
8. [Operação do dia a dia](#operação-do-dia-a-dia)
9. [Ações que removem recursos ou dados](#ações-que-removem-recursos-ou-dados)
10. [Decisões técnicas](#decisões-técnicas)
11. [Estimativa de custos](#estimativa-de-custos)
12. [Limitações conhecidas](#limitações-conhecidas)
13. [Diagnóstico de falhas comuns](#diagnóstico-de-falhas-comuns)

---

## Arquitetura

```
                Internet
                   │  HTTP 80 / HTTPS 443 (todos)      SSH 22 (somente admin_cidrs)
                   ▼
┌──────────────────────── VPC 10.20.0.0/16 (us-east-1) ────────────────────────────┐
│  Sub-rede pública 10.20.1.0/24                                                   │
│  ┌──────────────────────────────────────────────┐                                │
│  │ EC2 <instance_name>  (<instance_type>)        │◀── IP elástico (fixo)          │
│  │  container web: Nginx + React   :80 → :8080   │                                │
│  │  container api: Node.js/Express :3000 (interna)│                               │
│  └──────────────────────┬───────────────────────┘                                │
│                         │ TCP 27017 — somente a partir do SG da aplicação        │
│                         ▼                                                        │
│  Sub-rede privada 10.20.2.0/24 (sem IP público)                                  │
│  ┌──────────────────────────────────────────────┐   ┌─────────────────────────┐  │
│  │ EC2 <instance_name>-db  (t3.small)            │──▶│ Volume EBS gp3 20 GB    │  │
│  │  container MongoDB 8.2 (auth) 10.20.2.10:27017│   │ /srv/mongodb            │  │
│  │  kubeshop-backup.timer (diário)               │   │ (dados + dumps locais)  │  │
│  └───────────────┬──────────────────────────────┘   └─────────────────────────┘  │
│                  │ NAT Gateway (atualizações e imagens, só saída)                │
└──────────────────┼───────────────────────────────────────────────────────────────┘
                   ▼
            S3: <prefixo>-<ambiente> (dumps do MongoDB, versionado, privado)
```

| Requisito do escopo | Como é atendido |
|---|---|
| REQ-01 Servidores | 2 EC2 (aplicação e banco), em [terraform/main.tf](terraform/main.tf) |
| REQ-02 Banco isolado | MongoDB só na EC2 do banco, sem IP público, escutando em `127.0.0.1` e no IP privado |
| REQ-03 Rede privada | O security group do banco aceita a porta 27017 **apenas** do security group da aplicação |
| REQ-04 Acessos | SSH só por chave, a partir de `admin_cidrs`; o banco só é alcançado passando pela VM da app; credenciais só em GitHub Secrets; tarefas com segredo usam `no_log` |
| REQ-05 Persistência | Dados em volume EBS separado da VM (`prevent_destroy`), backups diários no S3 |

## Parâmetros do pipeline

Os parâmetros do enunciado aparecem no **Run workflow** do **Infra - operar** e mudam de fato a infraestrutura ou a configuração:

| Parâmetro | Exemplo | Quem usa | Efeito |
|---|---|---|---|
| `environment` | `dev` / `homolog` / `prod` | Terraform | Nomes e tags dos recursos (`kubeshop-<ambiente>-*`), arquivo de estado próprio (`kubeshop-<ambiente>.tfstate`) e bucket de backups próprio. Ambientes não se misturam. |
| `instance_name` | `vm-pm04` | Terraform | Nome da EC2 da aplicação; a do banco vira `<nome>-db`. É uma tag: trocar **não recria** a VM. |
| `instance_type` | `t3.micro` → `t3.small` | Terraform | Tamanho da EC2 da aplicação. A AWS para e liga a **mesma** VM (atualização no lugar); o IP elástico não muda. |
| `docker_image` | `ghcr.io/allandomini/kubeshop` | Ansible | Prefixo das imagens: `<prefixo>-api:<tag>` e `<prefixo>-web:<tag>`. Vazio = constrói as imagens na VM a partir do commit. |
| `docker_tag` | `1.0.0` → `1.0.1` | Ansible | Versão das imagens (tag explícita). Trocar a tag baixa a imagem nova e recria só os containers afetados. |
| `update_os` | `true` / `false` | Ansible | Aplica (`apt upgrade`) ou não as atualizações do sistema operacional. |
| `extra_packages` | `htop,tree` | Ansible | Instala pacotes adicionais; os nomes são validados antes de chegar ao `apt`. |

As imagens com tag explícita são publicadas pelo workflow **Imagens - publicar** ([imagens.yml](.github/workflows/imagens.yml)) em `ghcr.io/<dono>/kubeshop-api` e `kubeshop-web`.

## Estrutura do repositório

```
aplicativos/backend/     API Node.js/Express (+ testes, Dockerfile)
aplicativos/frontend/    React + Vite, Nginx (+ testes, Dockerfile, nginx.conf)
docker/mongodb/          scripts do MongoDB (usuário da API e verificação de saúde)
compose.yaml             execução local completa
roteiros/                setup.mjs/.sh/.ps1 (prepara e sobe) e smoke.mjs (teste rápido)
test/browser/            teste de navegador (Playwright)
terraform/               infraestrutura na AWS
ansible/                 configuração das VMs (roles common, docker, mongodb, app, backup)
.github/                 workflows (validar, operar, backup, imagens) e ações compostas
evidencias/              PDF de entrega com as evidências
VALIDAÇÃO.md             relatório de validação
```

## Execução local

Pré-requisitos: **Node.js 24.15+** e **Docker** com Compose v2.

```bash
node roteiros/setup.mjs
```

O script cria o `.env` com senhas aleatórias (sem mostrá-las), sobe os serviços e espera a loja responder em **http://localhost:8080**. Depois: `npm run smoke` (teste do fluxo), `npm test` (unitários), `docker compose down` (para; os pedidos ficam no volume).

## Configuração inicial (AWS Academy + GitHub)

1. **AWS Academy:** abra o *Learner Lab*, clique em **Start Lab** e espere o indicador ficar verde. Em **AWS Details → AWS CLI → Show**, copie `aws_access_key_id`, `aws_secret_access_key` e `aws_session_token`. Eles **expiram ao fim da sessão** (cerca de 4 h): a cada nova sessão, atualize os três segredos no GitHub.
2. **Bucket do estado do Terraform** (uma vez, no terminal com as credenciais exportadas):
   ```bash
   aws s3api create-bucket --bucket kubeshop-tfstate-505614 --region us-east-1
   aws s3api put-bucket-versioning --bucket kubeshop-tfstate-505614 --versioning-configuration Status=Enabled
   ```
3. **Chave SSH** da equipe: `ssh-keygen -t ed25519 -f ~/.ssh/kubeshop`.
4. **GitHub → Settings → Secrets and variables → Actions:**

   | Secret | Valor |
   |---|---|
   | `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN` | do AWS Details (atualizar a cada sessão) |
   | `SSH_PRIVATE_KEY` | conteúdo de `~/.ssh/kubeshop` |
   | `KUBESHOP_MONGO_ROOT_PASSWORD`, `KUBESHOP_MONGO_APP_PASSWORD` | `openssl rand -base64 32`, uma para cada |
   | `REGISTRY_TOKEN` (opcional) | token com `read:packages`, só se as imagens do GHCR forem privadas |

   | Variable | Exemplo |
   |---|---|
   | `TFSTATE_BUCKET` | `kubeshop-tfstate-505614` |
   | `BACKUP_BUCKET_PREFIX` | `kubeshop-backups-505614` (o bucket final é `<prefixo>-<ambiente>`) |
   | `SSH_PUBLIC_KEY` | conteúdo de `~/.ssh/kubeshop.pub` |
   | `ADMIN_CIDRS` | `["SEU_IP/32"]` (`curl -s ifconfig.me`) |
   | `AWS_REGION` (opcional) | `us-east-1` (padrão) |
   | `INSTANCE_PROFILE_NAME` (opcional) | fora do Academy, um perfil com acesso ao S3 (no Academy o padrão `LabInstanceProfile` já serve) |
   | `REGISTRY_USER` (opcional) | usuário do GitHub, junto com `REGISTRY_TOKEN` |

5. **Environments:** crie `producao`, `producao-destrutivo` e `producao-leitura`. Os dois primeiros podem ter *Required reviewers*.
6. **Imagens:** rode **Imagens - publicar** com `tag = 1.0.0` e depois `1.0.1`. Em *Packages*, deixe `kubeshop-api` e `kubeshop-web` públicos (ou use `REGISTRY_USER`/`REGISTRY_TOKEN`).

## Pipelines

| Workflow | Quando roda | O que faz |
|---|---|---|
| **Infra - validar** | todo PR e push na `main` | `terraform fmt/validate`, `ansible-lint`, `shellcheck` e a execução local (Compose + smoke + navegador). Sem segredos. |
| **Infra - operar** | manual, com os parâmetros | `planejar`, `provisionar`, `configurar`, `implantar-app`, `verificar`, `desativar` |
| **Infra - backup** | diário e manual | confere o backup da madrugada; `backup`, `listar`, `verificar`, `restaurar` |
| **Imagens - publicar** | manual ou tag `v*` | publica `kubeshop-api` e `kubeshop-web` no GHCR com tag explícita |

No **provisionar**, o pipeline roda `terraform plan` → aprovação → `terraform apply` (só se o plano for igual ao aprovado) → gera o inventário do Ansible **a partir das saídas do Terraform** → `ansible-playbook site.yml` com os parâmetros → verificação (saúde, porta 27017 fechada pela internet, smoke test). Cada job abre o SSH só para o IP do runner e fecha ao final.

## Cenários de teste do enunciado

| Cenário | Como executar no pipeline | O que mostrar |
|---|---|---|
| 1. Criação inicial | **Infra - operar**, `provisionar`, `environment=dev`, `instance_type=t3.micro`, `docker_tag=1.0.0`, `update_os=false`, `extra_packages=htop` | `Apply complete! Resources: 31 added`; `PLAY RECAP` sem falhas; loja no ar em `store_url` |
| 2. Atualização | `provisionar` de novo com `instance_type=t3.small`, `docker_tag=1.0.1`, `update_os=true`, `extra_packages=htop,tree` | plano com `0 to destroy` e a EC2 com o **mesmo ID**; Ansible com `changed>0`; `/api/info` mostra `1.0.1`; pedidos preservados |
| 3. Reexecução | `provisionar` com os mesmos parâmetros do cenário 2 | `No changes` no Terraform e `changed=0` no Ansible |

Os cenários já foram executados fora da nuvem: o Terraform contra um emulador da AWS e o Ansible contra VMs Ubuntu simuladas (veja [VALIDAÇÃO.md](VALIDAÇÃO.md) e o PDF em `evidencias/`).

## Operação do dia a dia

As rotinas rodam pelo pipeline. O equivalente local (em `ansible/`, com o inventário gerado por `terraform output -raw ansible_inventory > inventory.local.ini` e as senhas exportadas) serve para diagnóstico:

| Rotina | Comando |
|---|---|
| Configurar/atualizar tudo | `ansible-playbook site.yml -e docker_tag=1.0.1 -e update_os=true -e extra_packages=htop,tree` |
| Só a aplicação | `ansible-playbook site.yml --tags app -e docker_image=ghcr.io/allandomini/kubeshop -e docker_tag=1.0.1` |
| Saúde | `ansible-playbook site.yml --tags verificar` |
| Logs da API | `ansible app -a "docker compose -f /opt/kubeshop/compose.yaml logs --tail=100 api"` |
| Logs do MongoDB | `ansible db -a "docker logs --tail=100 kubeshop-mongo"` |
| Backup agora / listar | `ansible-playbook backup.yml` / `ansible-playbook backup.yml -e acao=listar` |

## Ações que removem recursos ou dados

| Ação | Como | Efeito |
|---|---|---|
| Restaurar backup | **Infra - backup → `restaurar`** com `confirmacao=SIM` | substitui os pedidos atuais (faz antes um backup de segurança) |
| Desativar | **Infra - operar → `desativar`** com `confirmacao=DESATIVAR` | backup final; destrói VMs, rede, NAT e IPs; **preserva** o volume EBS e o bucket de backups |

Depois de desativar continuam existindo (e podem gerar custo): o volume EBS de dados, o bucket de backups e o bucket do estado. Para reprovisionar mantendo os dados, importe o volume e o bucket (`terraform import aws_ebs_volume.mongo_data vol-...` e `terraform import aws_s3_bucket.backups <bucket>`) antes do `provisionar`.

## Decisões técnicas

| Decisão | Justificativa |
|---|---|
| **AWS, us-east-1** | O AWS Academy (Learner Lab) dá crédito sem cartão e permite us-east-1. O enunciado aceita qualquer provedor compatível com Terraform. |
| **EC2 t3.micro (app) e t3.small (banco)** | t3.micro é o tamanho do enunciado e atende Nginx + API usando imagens prontas; o MongoDB ganha 2 GB de RAM para o cache. O tamanho da app é parâmetro do pipeline. |
| **IP elástico na aplicação** | Trocar `instance_type` para e liga a VM; sem IP elástico o endereço público mudaria. |
| **Volume EBS separado** | Os dados sobrevivem à troca ou recriação da VM do banco. |
| **NAT Gateway** | A VM do banco não tem IP público e precisa de saída para atualizações e imagens. É a maior parcela de custo. |
| **Regras de SG como recursos separados** | O Terraform não apaga as regras temporárias de SSH que o pipeline cria. |
| **Estado no S3 com `use_lockfile`** | Estado remoto, versionado, com trava, um arquivo por ambiente. |
| **Ansible com parâmetros por `-e @arquivo.json`** | O pipeline monta o JSON com `jq`: nenhum valor digitado é interpretado pelo shell. |
| **Imagens no GHCR com tag explícita** | Reprodutível, como recomenda o enunciado; a troca de tag é a "atualização controlada". |
| **Backup com AWS CLI em container e perfil de instância** | Nenhuma chave gravada na VM; o `LabInstanceProfile` do Academy dá acesso ao S3. |

## Estimativa de custos

**Premissas:** AWS, `us-east-1`, preços de lista em USD (sob demanda), 730 h/mês com tudo ligado. Confira na [calculadora oficial](https://calculator.aws/) antes de decidir.

| Item | Quantidade | Preço de lista | Custo mensal |
|---|---|---|---|
| EC2 app `t3.micro` | 730 h | US$ 0,0104/h | US$ 7,59 |
| EC2 db `t3.small` | 730 h | US$ 0,0208/h | US$ 15,18 |
| EBS gp3 | 2 × 20 GB (sistema) + 20 GB (dados) | US$ 0,08/GB | US$ 4,80 |
| NAT Gateway | 730 h | US$ 0,045/h | US$ 32,85 |
| IPv4 público | 2 (IP elástico da app + NAT) | US$ 0,005/h cada | US$ 7,30 |
| S3 (dumps) e transferência | < 1 GB | — | ~US$ 0,10 |
| **Total** | | | **≈ US$ 68/mês** |

Uma demonstração de 3 horas custa cerca de **US$ 0,30**. No **AWS Academy** o custo sai do crédito do laboratório (sem cartão). Quando a sessão termina, o Learner Lab para as EC2, mas NAT Gateway, IPs e volumes continuam cobrando do crédito: rode **`desativar`** depois de apresentar. Onde reduzir: o NAT Gateway é quase metade do total.

## Limitações conhecidas

- **Credenciais do Academy expiram** a cada sessão (cerca de 4 h): atualize `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` e `AWS_SESSION_TOKEN` antes de rodar o pipeline. A primeira etapa confere as credenciais e para com uma mensagem clara se estiverem vencidas.
- **Sem alta disponibilidade:** uma instância de cada serviço, em uma zona.
- **Sem TLS:** HTTP; a porta 443 já está liberada para quando houver domínio.
- **Achados aceitos na análise de segurança (Trivy), anotados no código:** loja aberta ao público, saída livre das VMs, sem logs de acesso no bucket, criptografia com chave da AWS (sem KMS próprio) e sem VPC Flow Logs (exigem papel no IAM, bloqueado no Academy).
- **Validação sem nuvem:** os cenários foram executados contra um emulador da AWS (Terraform) e VMs simuladas (Ansible). No emulador, a reexecução mostrou 4 diferenças que são limitações conhecidas dele, não da configuração. A confirmação final é a execução no Learner Lab.

## Diagnóstico de falhas comuns

| Sintoma | Causa provável | O que fazer |
|---|---|---|
| Pipeline: `Credenciais da AWS inválidas ou expiradas` | sessão do Learner Lab encerrada | **Start Lab** e atualize os 3 segredos |
| `terraform apply`: `BucketAlreadyExists` | prefixo de bucket já usado na AWS | mude `BACKUP_BUCKET_PREFIX` |
| `terraform apply`: `UnauthorizedOperation` | restrição do Learner Lab (tipo de instância ou serviço) | use `t3.micro`/`t3.small` e a região `us-east-1` |
| Loja não abre | containers parados ou imagem não encontrada | `ansible app -a "docker compose -f /opt/kubeshop/compose.yaml ps"`; confira se as imagens do GHCR são públicas |
| `pull access denied` no Ansible | pacote do GHCR privado | torne-o público ou cadastre `REGISTRY_USER`/`REGISTRY_TOKEN` |
| Backup com `enviado=nao` | sem bucket no inventário | gere o inventário pelo Terraform (`terraform output -raw ansible_inventory`) |
| Pipeline: `O SSH não respondeu a tempo` | VM parada (fim da sessão do Lab) | inicie o laboratório e rode de novo |
