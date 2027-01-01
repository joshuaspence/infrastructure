resource "google_project" "pogo_utils" {
  name       = "pogo-utils"
  project_id = "pogo-utils"
  org_id     = data.google_organization.main.org_id
}

resource "google_project_service" "pogo_utils_drive" {
  project = google_project.pogo_utils.project_id
  service = "drive.googleapis.com"
}

output "pogo_utils_oauth_setup" {
  description = "Console steps for the pogo-utils Google Drive OAuth client, which have no API."
  value       = <<-EOT

    1. Consent screen, user type EXTERNAL, app name "pogo-utils", authorised domain pogo-utils.com:
       https://console.cloud.google.com/auth/overview?project=${google_project.pogo_utils.project_id}

    2. Add scope https://www.googleapis.com/auth/drive.appdata
       It is non-sensitive, so publishing needs no verification unless a logo is uploaded.

    3. Branding: set the home page https://pogo-utils.com and a privacy policy link, which publishing
       requires. Leave the logo out, since one forces verification:
       https://console.cloud.google.com/auth/branding?project=${google_project.pogo_utils.project_id}

    4. Publish the app (Audience, "Publish app") so accounts other than the test users can sign in:
       https://console.cloud.google.com/auth/audience?project=${google_project.pogo_utils.project_id}

    5. OAuth client ID, application type "Web application", JavaScript origins
       https://pogo-utils.com and http://localhost:8000:
       https://console.cloud.google.com/auth/clients?project=${google_project.pogo_utils.project_id}

    6. Put the client ID in CLIENT_ID in pogo-utils' src/drive-client.ts. Discard the client secret.

  EOT
}

#===============================================================================
# API
#===============================================================================

# The client has to exist before Cognito can use it and Google has no API to make one, so its settings are here rather
# than in an output. The redirect URI is where Cognito takes Google's answer.
variable "pogo_utils_google_client" {
  description = <<-EOT
    Google OAuth client that Cognito signs pogo-utils' readers in with. Make one of type "Web application", with the
    redirect URI https://auth.pogo-utils.com/oauth2/idpresponse, at
    https://console.cloud.google.com/auth/clients?project=pogo-utils
  EOT
  sensitive   = true

  type = object({
    id     = string
    secret = string
  })
}

locals {
  pogo_utils_zone = aws_route53_zone.main["pogo-utils.com"]

  # The site, and `pnpm serve`.
  pogo_utils_origins = ["https://${local.pogo_utils_zone.name}", "http://localhost:8000"]

  pogo_utils_api_methods = ["DELETE", "GET", "PUT"]
}

resource "aws_dynamodb_table" "pogo_utils" {
  name                        = "pogo-utils"
  billing_mode                = "PAY_PER_REQUEST"
  hash_key                    = "user"
  range_key                   = "key"
  deletion_protection_enabled = true

  # The `sub` Cognito gives the reader.
  attribute {
    name = "user"
    type = "S"
  }

  # The site's own name for what is saved, such as `pokedex:marks:shiny`.
  attribute {
    name = "key"
    type = "S"
  }

  point_in_time_recovery {
    enabled = true
  }
}

resource "aws_cloudwatch_log_group" "pogo_utils_api" {
  name              = "/aws/lambda/pogo-utils-api"
  retention_in_days = 14
}

data "aws_iam_policy_document" "pogo_utils_api_assume" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "pogo_utils_api" {
  statement {
    actions = [
      "dynamodb:BatchWriteItem",
      "dynamodb:DeleteItem",
      "dynamodb:GetItem",
      "dynamodb:PutItem",
      "dynamodb:Query",
      "dynamodb:UpdateItem",
    ]
    resources = [aws_dynamodb_table.pogo_utils.arn]
  }

  statement {
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
    ]
    resources = ["${aws_cloudwatch_log_group.pogo_utils_api.arn}:*"]
  }
}

resource "aws_iam_role" "pogo_utils_api" {
  name               = "pogo-utils-api"
  assume_role_policy = data.aws_iam_policy_document.pogo_utils_api_assume.json
}

resource "aws_iam_role_policy" "pogo_utils_api" {
  role   = aws_iam_role.pogo_utils_api.name
  policy = data.aws_iam_policy_document.pogo_utils_api.json
}

# What the function answers until pogo-utils first deploys to it.
data "archive_file" "pogo_utils_api" {
  type        = "zip"
  output_path = "${path.root}/.terraform/pogo-utils-api.zip"

  source {
    filename = "index.mjs"
    content  = "export const handler = async () => ({ statusCode: 503 });\n"
  }
}

resource "aws_lambda_function" "pogo_utils_api" {
  function_name = "pogo-utils-api"
  role          = aws_iam_role.pogo_utils_api.arn
  runtime       = "nodejs24.x"
  architectures = ["arm64"]
  handler       = "index.handler"
  filename      = data.archive_file.pogo_utils_api.output_path
  memory_size   = 256
  timeout       = 10

  environment {
    variables = {
      TABLE_NAME = aws_dynamodb_table.pogo_utils.name
    }
  }

  logging_config {
    log_format = "JSON"
    log_group  = aws_cloudwatch_log_group.pogo_utils_api.name
  }

  # The code is pogo-utils', whose workflow deploys it.
  lifecycle {
    ignore_changes = [filename]
  }
}

resource "aws_apigatewayv2_api" "pogo_utils" {
  name                         = "pogo-utils"
  protocol_type                = "HTTP"
  disable_execute_api_endpoint = true

  cors_configuration {
    allow_headers = ["authorization", "content-type"]
    allow_methods = local.pogo_utils_api_methods
    allow_origins = local.pogo_utils_origins
    max_age       = 60 * 60
  }
}

resource "aws_apigatewayv2_authorizer" "pogo_utils" {
  name             = "cognito"
  api_id           = aws_apigatewayv2_api.pogo_utils.id
  authorizer_type  = "JWT"
  identity_sources = ["$request.header.Authorization"]

  jwt_configuration {
    audience = [aws_cognito_user_pool_client.pogo_utils.id]
    issuer   = "https://${aws_cognito_user_pool.pogo_utils.endpoint}"
  }
}

resource "aws_apigatewayv2_integration" "pogo_utils" {
  api_id                 = aws_apigatewayv2_api.pogo_utils.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.pogo_utils_api.invoke_arn
  payload_format_version = "2.0"
}

# A route for each method rather than `$default`, which would take a browser's CORS preflight too and refuse it for the
# token that a preflight never carries.
resource "aws_apigatewayv2_route" "pogo_utils" {
  api_id             = aws_apigatewayv2_api.pogo_utils.id
  route_key          = "${each.key} /{proxy+}"
  target             = "integrations/${aws_apigatewayv2_integration.pogo_utils.id}"
  authorization_type = "JWT"
  authorizer_id      = aws_apigatewayv2_authorizer.pogo_utils.id
  for_each           = toset(local.pogo_utils_api_methods)
}

resource "aws_apigatewayv2_stage" "pogo_utils" {
  api_id      = aws_apigatewayv2_api.pogo_utils.id
  name        = "$default"
  auto_deploy = true

  # AWS has no spending cap, so this is what bounds the bill.
  default_route_settings {
    throttling_burst_limit = 20
    throttling_rate_limit  = 10
  }
}

resource "aws_lambda_permission" "pogo_utils_api" {
  function_name = aws_lambda_function.pogo_utils_api.function_name
  action        = "lambda:InvokeFunction"
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.pogo_utils.execution_arn}/*/*"
}

resource "aws_acm_certificate" "pogo_utils_api" {
  domain_name       = "api.${local.pogo_utils_zone.name}"
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_acm_certificate_validation" "pogo_utils_api" {
  certificate_arn         = aws_acm_certificate.pogo_utils_api.arn
  validation_record_fqdns = [aws_route53_record.pogo_utils_certificate["api"].fqdn]
}

resource "aws_apigatewayv2_domain_name" "pogo_utils" {
  domain_name = aws_acm_certificate.pogo_utils_api.domain_name

  domain_name_configuration {
    certificate_arn = aws_acm_certificate_validation.pogo_utils_api.certificate_arn
    endpoint_type   = "REGIONAL"
    security_policy = "TLS_1_2"
  }
}

resource "aws_apigatewayv2_api_mapping" "pogo_utils" {
  api_id      = aws_apigatewayv2_api.pogo_utils.id
  domain_name = aws_apigatewayv2_domain_name.pogo_utils.id
  stage       = aws_apigatewayv2_stage.pogo_utils.id
}

resource "aws_route53_record" "pogo_utils_api" {
  zone_id = local.pogo_utils_zone.zone_id
  name    = "api"
  type    = "A"

  alias {
    name                   = aws_apigatewayv2_domain_name.pogo_utils.domain_name_configuration[0].target_domain_name
    zone_id                = aws_apigatewayv2_domain_name.pogo_utils.domain_name_configuration[0].hosted_zone_id
    evaluate_target_health = false
  }
}

resource "aws_route53_record" "pogo_utils_certificate" {
  zone_id = local.pogo_utils_zone.zone_id
  name    = each.value.resource_record_name
  type    = each.value.resource_record_type
  ttl     = 60 * 60
  records = [each.value.resource_record_value]

  for_each = {
    api  = one(aws_acm_certificate.pogo_utils_api.domain_validation_options)
    auth = one(aws_acm_certificate.pogo_utils_auth.domain_validation_options)
  }
}

#===============================================================================
# Sign-in
#===============================================================================

resource "aws_cognito_user_pool" "pogo_utils" {
  name                = "pogo-utils"
  deletion_protection = "ACTIVE"

  # Readers come through Google, which this leaves open. Without it anyone could also make accounts with a password, by
  # calling Cognito with the client ID that the site shows.
  admin_create_user_config {
    allow_admin_create_user_only = true
  }
}

resource "aws_cognito_identity_provider" "pogo_utils_google" {
  user_pool_id  = aws_cognito_user_pool.pogo_utils.id
  provider_name = "Google"
  provider_type = "Google"

  provider_details = {
    authorize_scopes = "email openid"
    client_id        = var.pogo_utils_google_client.id
    client_secret    = var.pogo_utils_google_client.secret
  }

  attribute_mapping = {
    email          = "email"
    email_verified = "email_verified"
    username       = "sub"
  }
}

# No secret, which a page could not keep.
resource "aws_cognito_user_pool_client" "pogo_utils" {
  name                                 = "pogo-utils"
  user_pool_id                         = aws_cognito_user_pool.pogo_utils.id
  supported_identity_providers         = [aws_cognito_identity_provider.pogo_utils_google.provider_name]
  allowed_oauth_flows_user_pool_client = true
  allowed_oauth_flows                  = ["code"]
  allowed_oauth_scopes                 = ["email", "openid"]
  callback_urls                        = formatlist("%s/", local.pogo_utils_origins)
  logout_urls                          = formatlist("%s/", local.pogo_utils_origins)
  explicit_auth_flows                  = ["ALLOW_REFRESH_TOKEN_AUTH"]
  prevent_user_existence_errors        = "ENABLED"
}

# In `us-east-1`, the only region that Cognito takes a domain's certificate from.
resource "aws_acm_certificate" "pogo_utils_auth" {
  domain_name       = "auth.${local.pogo_utils_zone.name}"
  validation_method = "DNS"
  provider          = aws.us_east_1

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_acm_certificate_validation" "pogo_utils_auth" {
  certificate_arn         = aws_acm_certificate.pogo_utils_auth.arn
  validation_record_fqdns = [aws_route53_record.pogo_utils_certificate["auth"].fqdn]
  provider                = aws.us_east_1
}

# On the site's own domain, which Google's consent screen already lists.
resource "aws_cognito_user_pool_domain" "pogo_utils" {
  domain          = aws_acm_certificate.pogo_utils_auth.domain_name
  certificate_arn = aws_acm_certificate_validation.pogo_utils_auth.certificate_arn
  user_pool_id    = aws_cognito_user_pool.pogo_utils.id

  # Cognito refuses a domain whose parent has no A record.
  depends_on = [aws_route53_record.github_pages_apex_ipv4]
}

resource "aws_route53_record" "pogo_utils_auth" {
  zone_id = local.pogo_utils_zone.zone_id
  name    = "auth"
  type    = "A"

  alias {
    name                   = aws_cognito_user_pool_domain.pogo_utils.cloudfront_distribution
    zone_id                = aws_cognito_user_pool_domain.pogo_utils.cloudfront_distribution_zone_id
    evaluate_target_health = false
  }
}

output "pogo_utils_user_pool_client_id" {
  description = "What the site signs readers in with. No secret, since every sign-in shows it."
  value       = aws_cognito_user_pool_client.pogo_utils.id
}

#===============================================================================
# Deployment
#===============================================================================

data "github_repository" "pogo_utils" {
  full_name = "${data.github_organization.main.login}/pogo-utils"
}

resource "aws_iam_openid_connect_provider" "github_actions" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_policy_document" "pogo_utils_deploy_assume" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github_actions.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = aws_iam_openid_connect_provider.github_actions.client_id_list
    }

    # GitHub puts the owner's and the repository's IDs in the subject of any repository made since
    # [15 July 2026](https://blog.github.com/changelog/2026-04-23-immutable-subject-claims-for-github-actions-oidc-tokens/).
    # The repository's is enough to tell it by, so the owner's is left open.
    condition {
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"

      values = [format(
        "repo:%s@*/%s@%s:ref:refs/heads/%s",
        data.github_organization.main.login,
        data.github_repository.pogo_utils.name,
        data.github_repository.pogo_utils.repo_id,
        data.github_repository.pogo_utils.default_branch,
      )]
    }
  }
}

data "aws_iam_policy_document" "pogo_utils_deploy" {
  statement {
    actions = [
      "lambda:GetFunctionConfiguration",
      "lambda:UpdateFunctionCode",
    ]
    resources = [aws_lambda_function.pogo_utils_api.arn]
  }
}

resource "aws_iam_role" "pogo_utils_deploy" {
  name               = "pogo-utils-deploy"
  assume_role_policy = data.aws_iam_policy_document.pogo_utils_deploy_assume.json
}

resource "aws_iam_role_policy" "pogo_utils_deploy" {
  role   = aws_iam_role.pogo_utils_deploy.name
  policy = data.aws_iam_policy_document.pogo_utils_deploy.json
}

resource "github_actions_variable" "pogo_utils_deploy_role" {
  repository    = data.github_repository.pogo_utils.name
  variable_name = "AWS_DEPLOY_ROLE_ARN"
  value         = aws_iam_role.pogo_utils_deploy.arn
}

#===============================================================================
# Budget
#===============================================================================

# Counted by service, as only pogo-utils uses these here and a tag would have to be activated in the billing console.
resource "aws_budgets_budget" "pogo_utils" {
  name         = "pogo-utils"
  budget_type  = "COST"
  limit_amount = "10"
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  cost_filter {
    name = "Service"

    values = [
      "AWS Lambda",
      "Amazon API Gateway",
      "Amazon Cognito",
      "Amazon DynamoDB",
      "AmazonCloudWatch",
    ]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    notification_type          = "ACTUAL"
    threshold                  = 50
    threshold_type             = "PERCENTAGE"
    subscriber_email_addresses = [googleworkspace_group.sysadmin.email]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    notification_type          = "FORECASTED"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    subscriber_email_addresses = [googleworkspace_group.sysadmin.email]
  }
}
