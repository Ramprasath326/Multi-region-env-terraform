module "vpc" {
  source = "git::https://github.com/Ramprasath326/Multi-region-env-terraform.git//modules/vpc?ref=v1.0.0"

  name       = "${var.env}-use2"
  cidr_block = var.cidr_block
  az_count   = var.az_count
  nat_mode   = var.nat_mode
}

module "ecr" {
  source = "git::https://github.com/Ramprasath326/Multi-region-env-terraform.git//modules/ecr?ref=v1.0.0"

  name         = "${var.env}-app"
  force_delete = var.env != "prod"
}

module "alb" {
  count  = var.enable_alb ? 1 : 0
  source = "git::https://github.com/Ramprasath326/Multi-region-env-terraform.git//modules/alb?ref=v1.0.0"

  name                = "${var.env}-use2"
  vpc_id              = module.vpc.vpc_id
  vpc_cidr            = var.cidr_block
  public_subnet_ids   = values(module.vpc.public_subnet_ids)
  deletion_protection = var.alb_deletion_protection
}

data "aws_region" "current" {}

# The secret container is managed here. Its VALUE is set out-of-band, because the
# read-only plan role must never be able to read secret values.
resource "aws_secretsmanager_secret" "app" {
  name                    = "${var.env}/app/secret-key"
  recovery_window_in_days = var.env == "prod" ? 30 : 0
}

module "ecs_service" {
  count  = var.enable_service ? 1 : 0
  source = "git::https://github.com/Ramprasath326/Multi-region-env-terraform.git//modules/ecs-service?ref=v1.0.0"

  name                  = "${var.env}-use2"
  region                = data.aws_region.current.name
  vpc_id                = module.vpc.vpc_id
  subnet_ids            = values(module.vpc.private_subnet_ids)
  container_image       = var.image_tag == "" ? var.container_image : "${module.ecr.repository_url}:${var.image_tag}"
  attach_to_alb         = var.enable_alb
  target_group_arn      = one(module.alb[*].target_group_arn)
  alb_security_group_id = one(module.alb[*].security_group_id)
  secrets               = { APP_SECRET = aws_secretsmanager_secret.app.arn }

  # NAT and routes first, and the listener before the service registers
  depends_on = [module.vpc, module.alb]
}

data "aws_caller_identity" "current" {}

# Replicate prod images to Oregon, so the second region pulls from its own registry
resource "aws_ecr_replication_configuration" "to_oregon" {
  replication_configuration {
    rule {
      destination {
        region      = "us-west-2"
        registry_id = data.aws_caller_identity.current.account_id
      }

      repository_filter {
        filter      = "prod-"
        filter_type = "PREFIX_MATCH"
      }
    }
  }
}
