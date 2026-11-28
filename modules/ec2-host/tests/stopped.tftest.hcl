# A stopped instance has no public IP, so the provider reads
# associate_public_ip_address back as false for a host launched with one. That
# mustn't plan as a replacement (it's ForceNew). Applies against a mocked AWS
# provider, then plans as if the attribute had drifted.

mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{}" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_subnet" {
    defaults = { vpc_id = "vpc-mock", availability_zone = "us-east-1a" }
  }
  mock_data "aws_ssm_parameter" {
    defaults = { insecure_value = "ami-fromssm", value = "ami-fromssm" }
  }
  # Applied resources get random values; these are validated as ARNs.
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/mock" }
  }
  mock_resource "aws_iam_instance_profile" {
    defaults = { arn = "arn:aws:iam::123456789012:instance-profile/mock" }
  }
}

variables {
  name      = "parked"
  subnet_id = "subnet-a"
}

# What a stopped host's refresh looks like: the state holds false.
run "launched_while_reading_no_public_ip" {
  command = apply
  variables {
    associate_public_ip_address = false
  }
}

run "public_ip_read_back_differently_plans_no_replacement" {
  command = plan
  variables {
    associate_public_ip_address = true
  }

  assert {
    condition     = aws_instance.this.associate_public_ip_address == false
    error_message = "A difference in associate_public_ip_address must be ignored: it would replace the instance (a stopped one reads back false)."
  }
}
