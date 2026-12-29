variable "domains" {
  type = map(object({
    type = string

    dkim = optional(object({
      public_key = string
    }))

    github_pages = optional(object({
      repository = string

      verification = optional(object({
        username = string
        value    = string
      }))
    }))

    github_verification = optional(object({
      organization = string
      value        = string
    }))

    google_site_verification = optional(object({
      key   = string
      value = string
    }))

    domain_registration = object({
      registrar = string
    })
  }))
}

locals {
  primary_domain    = one([for domain_name, domain in var.domains : domain_name if domain.type == "primary"])
  secondary_domains = [for domain_name, domain in var.domains : domain_name if domain.type == "secondary"]
  alias_domains     = [for domain_name, domain in var.domains : domain_name if domain.type == "alias"]

  # A `project` domain only serves a website, so Google Workspace does not know about it and it has no mail.
  mail_domains = { for domain_name, domain in var.domains : domain_name => domain if domain.type != "project" }
}

resource "aws_route53_zone" "main" {
  name     = each.key
  for_each = var.domains
}

resource "aws_route53_record" "caa" {
  zone_id = aws_route53_zone.main[each.key].zone_id
  name    = ""
  type    = "CAA"
  ttl     = 60 * 60

  records = flatten([
    formatlist("0 issue \"%s\"", ["amazon.com", "letsencrypt.org"]),
    format("0 iodef \"mailto:%s\"", googleworkspace_group.sysadmin.email),
  ])

  for_each = var.domains
}

resource "aws_route53_record" "dkim" {
  zone_id  = aws_route53_zone.main[each.key].zone_id
  name     = "google._domainkey"
  type     = "TXT"
  ttl      = 60 * 60
  records  = [join("\"\"", [for chunk in chunklist(split("", format("v=DKIM1; k=rsa; p=%s", each.value.public_key)), 255) : join("", chunk)])]
  for_each = { for domain_name, domain in var.domains : domain_name => domain.dkim if domain.dkim != null }
}

# TODO: Tweak DMARC policy (see https://dmarcian.com/dmarc-inspector/ and https://blog.returnpath.com/demystifying-the-dmarc-record/).
resource "aws_route53_record" "dmarc" {
  zone_id  = aws_route53_zone.main[each.key].zone_id
  name     = "_dmarc"
  type     = "TXT"
  ttl      = 60 * 60
  records  = [format("v=DMARC1; p=none; rua=mailto:%s", googleworkspace_group.dmarc_reports.email)]
  for_each = var.domains
}

resource "aws_route53_record" "github_pages_verification" {
  zone_id  = aws_route53_zone.main[each.key].zone_id
  name     = format("_github-pages-challenge-%s", each.value.username)
  type     = "TXT"
  ttl      = 24 * 60 * 60
  records  = [each.value.value]
  for_each = { for domain_name, domain in var.domains : domain_name => domain.github_pages.verification if try(domain.github_pages.verification, null) != null }
}

resource "aws_route53_record" "github_verification" {
  zone_id  = aws_route53_zone.main[each.key].zone_id
  name     = format("_gh-%s-o", each.value.organization)
  type     = "TXT"
  ttl      = 24 * 60 * 60
  records  = [each.value.value]
  for_each = { for domain_name, domain in var.domains : domain_name => domain.github_verification if domain.github_verification != null }
}

# TODO: Ideally the validation record would be pulled out of the GSuite API,
# see https://github.com/DeviaVir/terraform-provider-gsuite/issues/67.
resource "aws_route53_record" "google_site_verification" {
  zone_id  = aws_route53_zone.main[each.key].zone_id
  name     = each.value.key
  type     = "CNAME"
  ttl      = 24 * 60 * 60
  records  = [format("gv-%s.dv.googlehosted.com", each.value.value)]
  for_each = { for domain_name, domain in var.domains : domain_name => domain.google_site_verification if domain.google_site_verification != null }
}

resource "aws_route53_record" "mx" {
  zone_id = aws_route53_zone.main[each.key].zone_id
  name    = ""
  type    = "MX"
  ttl     = 60 * 60

  records = [
    "1 aspmx.l.google.com.",
    "5 alt1.aspmx.l.google.com.",
    "5 alt2.aspmx.l.google.com.",
    "10 alt3.aspmx.l.google.com.",
    "10 alt4.aspmx.l.google.com.",
  ]

  for_each = local.mail_domains
}

resource "aws_route53_record" "spf" {
  zone_id  = aws_route53_zone.main[each.key].zone_id
  name     = ""
  type     = "TXT"
  ttl      = 60 * 60
  records  = [contains(keys(local.mail_domains), each.key) ? "v=spf1 include:_spf.google.com -all" : "v=spf1 -all"]
  for_each = var.domains
}

resource "aws_route53_record" "home_assistant" {
  zone_id = aws_route53_zone.main["spence.network"].zone_id
  name    = "homeassistant"
  type    = "CNAME"
  ttl     = 60 * 60
  records = ["x3fjq8zfm86p1bjfmut1852xach02obw.ui.nabu.casa"]
}

resource "aws_route53_record" "home_assistant_acme" {
  zone_id = aws_route53_zone.main["spence.network"].zone_id
  name    = "_acme-challenge.homeassistant"
  type    = "CNAME"
  ttl     = 60 * 60
  records = formatlist("_acme-challenge.%s", aws_route53_record.home_assistant.records)
}

resource "aws_route53_record" "vpn" {
  zone_id = aws_route53_zone.main["spence.network"].zone_id
  name    = "vpn"
  type    = "A"
  ttl     = 60 * 60
  records = [var.unifi_vpn.gateway]
}
