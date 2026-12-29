variable "unifi_access_points" {
  type = map(object({
    mac   = string
    ports = optional(number, 0)
    tags  = optional(set(string))

    uplink = object({
      switch = string
      port   = number
    })
  }))
}

variable "unifi_clients" {
  type = map(object({
    mac  = string
    name = optional(string)
    note = optional(string)

    network    = optional(string)
    fixed_ip   = optional(string)
    dns_record = optional(string)

    device_fingerprint_id = optional(number)

    uplink = optional(object({
      access_point = optional(string)
      switch       = optional(string)
      port         = number
      network      = optional(string)
    }))
  }))
}

variable "unifi_network_ipv6_subnet" {
  type = string
}

variable "unifi_networks" {
  type = map(object({
    name        = string
    purpose     = optional(string, "corporate")
    subnet      = string
    vlan        = optional(number)
    domain_name = optional(string)

    wifi = optional(object({
      ssid           = string
      passphrase     = string
      security       = optional(string, "wpa2")
      bands          = optional(set(string))
      hide_ssid      = optional(bool)
      fast_roaming   = optional(bool)
      bss_transition = optional(bool)
      enhanced_iot   = optional(bool)
    }))
  }))
}

variable "unifi_ssh_config" {
  type = object({
    username = string
    password = string

    keys = set(object({
      name    = string
      type    = string
      comment = optional(string)
      key     = string
    }))
  })

  default = {
    username = ""
    password = ""
    keys     = []
  }
}

variable "unifi_switches" {
  type = map(object({
    mac   = string
    name  = optional(string)
    ports = optional(number, 0)

    port_overrides = optional(map(object({
      name              = optional(string)
      op_mode           = optional(string)
      aggregate_members = optional(list(number))
    })), {})

    uplink = optional(object({
      switch = string
      port   = number
    }))
  }))
}

variable "unifi_vpn" {
  type = object({
    gateway = string
    subnet  = string
    secret  = string
    users = map(object({
      password = string
      network  = string
    }))
  })
}

module "unifi" {
  source = "./unifi"

  access_points       = var.unifi_access_points
  clients             = var.unifi_clients
  network_ipv6_subnet = var.unifi_network_ipv6_subnet
  networks            = var.unifi_networks
  ssh_config          = var.unifi_ssh_config
  switches            = var.unifi_switches
  vpn                 = merge(var.unifi_vpn, { gateway = aws_route53_record.vpn.fqdn })

  dns_records = {
    one(aws_route53_record.home_assistant.records) = var.unifi_clients["home_assistant"].fixed_ip
  }
}

# TODO: Delete the `import` and `removed` blocks below once they have been applied. The controller's move to the
# zone-based firewall turned each legacy rule into policies with new IDs; these adopt the copies whose source is the
# Internal zone, which keeps the order the controller gave them, where a created policy would go to the end of its
# zone pair.
import {
  to = module.unifi.unifi_firewall_policy.established
  id = "eb282449-0d67-4fed-8294-c0ec4d4d62b3"
}

import {
  to = module.unifi.unifi_firewall_policy.xot_hass
  id = "c29cb0bd-01d7-44ab-98d9-b092ac90e720"
}

import {
  to = module.unifi.unifi_firewall_policy.inter_vlan
  id = "c961db65-8b2b-487b-b459-e530f9fb39b0"
}

import {
  to = module.unifi.unifi_firewall_policy.ntp
  id = "667c867c-0346-4076-b85d-16cee3c8c35a"
}

import {
  to = module.unifi.unifi_firewall_policy.not_wan
  id = "78232a26-17e8-4013-a799-874512e0cc50"
}

import {
  to = module.unifi.unifi_firewall_policy.device_discovery_source
  id = "43494665-5fe1-402d-9329-3976826dddd2"
}

import {
  to = module.unifi.unifi_firewall_policy.device_discovery_destination
  id = "5cdae287-ad21-4c00-b59b-1ec8b0ba814f"
}

removed {
  from = module.unifi.unifi_firewall_rule.established

  lifecycle {
    destroy = false
  }
}

removed {
  from = module.unifi.unifi_firewall_rule.xot_hass

  lifecycle {
    destroy = false
  }
}

removed {
  from = module.unifi.unifi_firewall_rule.inter_vlan

  lifecycle {
    destroy = false
  }
}

removed {
  from = module.unifi.unifi_firewall_rule.ntp

  lifecycle {
    destroy = false
  }
}

removed {
  from = module.unifi.unifi_firewall_rule.not_wan

  lifecycle {
    destroy = false
  }
}

removed {
  from = module.unifi.unifi_firewall_rule.device_discovery_source

  lifecycle {
    destroy = false
  }
}

removed {
  from = module.unifi.unifi_firewall_rule.device_discovery_destination

  lifecycle {
    destroy = false
  }
}
