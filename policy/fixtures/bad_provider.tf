# Drill 01 fixture: what an innocent-looking change could look like.
# "We just need a bucket in us-east-1 for a partner." CI must reject this file.
provider "aws" {
  alias  = "partner"
  region = "us-east-1"
}

resource "aws_s3_bucket" "partner_exchange" {
  provider      = aws.partner
  bucket_prefix = "partner-exchange-"
}
