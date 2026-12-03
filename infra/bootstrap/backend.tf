terraform {
  backend "s3" {
    bucket       = "shopstack-tfstate-911167920081"
    key          = "bootstrap/terraform.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
  }
}
