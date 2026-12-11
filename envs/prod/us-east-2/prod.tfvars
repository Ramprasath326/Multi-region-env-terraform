env                     = "prod"
cidr_block              = "10.30.0.0/16"
az_count                = 3
nat_mode                = "per_az"
enable_alb              = true
enable_service          = true
alb_deletion_protection = false

image_tag = "ca58f9ae36cf"

