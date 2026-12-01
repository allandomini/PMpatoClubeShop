# ==========================================================
# KubeShop - Armazenamento do estado do Terraform (S3)
#
# O estado fica em um bucket S3, um arquivo por ambiente. O bucket do
# estado é criado UMA vez, à mão, antes do primeiro "terraform init":
#
#   aws s3api create-bucket --bucket <BUCKET_UNICO> --region us-east-1
#   aws s3api put-bucket-versioning --bucket <BUCKET_UNICO> \
#     --versioning-configuration Status=Enabled
#   aws s3api put-public-access-block --bucket <BUCKET_UNICO> \
#     --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
#
# Proteção e recuperação:
# - Bucket privado, criptografado e versionado: uma versão anterior do
#   estado pode ser restaurada (aws s3api list-object-versions /
#   get-object --version-id).
# - Trava de concorrência nativa (use_lockfile): duas execuções
#   simultâneas não corrompem o estado.
#
# Valores da conta em terraform/backend.hcl (ignorado pelo Git):
#   bucket = "<BUCKET_UNICO>"
#   region = "us-east-1"
#   key    = "kubeshop-prod.tfstate"   # um estado por ambiente
#
#   terraform init -backend-config=backend.hcl
#
# Para testar sem nuvem: terraform init -backend=false
# ==========================================================

terraform {
  backend "s3" {
    # Sobrescrito por ambiente: -backend-config="key=kubeshop-<ambiente>.tfstate".
    key          = "kubeshop-prod.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}
