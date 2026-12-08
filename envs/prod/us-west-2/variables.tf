variable "aws_account_id" {
  description = "The only AWS account Terraform may run against."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.aws_account_id))
    error_message = "aws_account_id must be a 12-digit AWS account ID."
  }
}

variable "env" {
  description = "Environment name."
  type        = string
}

variable "cidr_block" {
  type = string
}

variable "az_count" {
  type    = number
  default = 2
}

variable "nat_mode" {
  type    = string
  default = "none"
}
variable "enable_alb" {
  description = "Create the ALB. It bills hourly, so keep it off unless testing."
  type        = bool
  default     = false
}

variable "enable_service" {
  description = "Create the ECS service. Needs NAT egress and bills a little, so keep it off unless testing."
  type        = bool
  default     = false
}

variable "container_image" {
  description = "Image for the service. Placeholder until the pipeline pushes to ECR."
  type        = string
  default     = "public.ecr.aws/docker/library/nginx:stable"
}

variable "alb_deletion_protection" {
  description = "Block deletion of the ALB. True in real production; false here so test windows can be torn down by PR."
  type        = bool
  default     = false
}

variable "image_tag" {
  description = "Tag of the image in this environment's ECR repo. Empty keeps the placeholder container_image."
  type        = string
  default     = ""
}
