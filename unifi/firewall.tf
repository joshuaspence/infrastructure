data "unifi_firewall_zone" "internal" {
  name = "Internal"
}

data "unifi_firewall_zone" "external" {
  name = "External"
}

resource "unifi_firewall_group" "xot" {
  name = "XoT Networks"
  type = "address-group"

  members = [
    cidrsubnet(unifi_network.network["iot"].subnet, 0, 0),
    cidrsubnet(unifi_network.network["not"].subnet, 0, 0),
  ]
}

resource "unifi_firewall_policy" "established" {
  name                  = "Accept established/related connections from XoT networks to main network"
  action                = "ALLOW"
  protocol              = "all"
  connection_state_type = "RESPOND_ONLY"

  source = {
    zone_id         = data.unifi_firewall_zone.internal.id
    matching_target = "IP"
    ip_group_id     = unifi_firewall_group.xot.id
  }

  destination = {
    zone_id         = data.unifi_firewall_zone.internal.id
    matching_target = "NETWORK"
    network_ids     = [unifi_network.network["trusted"].id]
  }
}

resource "unifi_firewall_policy" "xot_hass" {
  name     = "Allow XoT networks to Home Assistant"
  action   = "ALLOW"
  protocol = "tcp"
  logging  = true

  source = {
    zone_id         = data.unifi_firewall_zone.internal.id
    matching_target = "IP"
    ip_group_id     = unifi_firewall_group.xot.id
  }

  destination = {
    zone_id         = data.unifi_firewall_zone.internal.id
    matching_target = "IP"
    ips             = [unifi_client.client["home_assistant"].fixed_ip]
  }
}

resource "unifi_firewall_policy" "inter_vlan" {
  name     = "Drop inter-VLAN traffic from XoT networks"
  action   = "BLOCK"
  protocol = "all"
  logging  = false

  source = {
    zone_id         = data.unifi_firewall_zone.internal.id
    matching_target = "IP"
    ip_group_id     = unifi_firewall_group.xot.id
  }

  destination = {
    zone_id         = data.unifi_firewall_zone.internal.id
    matching_target = "ANY"
  }
}

resource "unifi_firewall_policy" "ntp" {
  name     = "Allow outbound NTP traffic"
  action   = "ALLOW"
  protocol = "udp"

  source = {
    zone_id         = data.unifi_firewall_zone.internal.id
    matching_target = "ANY"
  }

  destination = {
    zone_id            = data.unifi_firewall_zone.external.id
    matching_target    = "ANY"
    port_matching_type = "SPECIFIC"
    port               = 123
  }
}

resource "unifi_firewall_policy" "not_wan" {
  name     = "Drop outbound NoT WAN traffic"
  action   = "BLOCK"
  protocol = "all"

  source = {
    zone_id         = data.unifi_firewall_zone.internal.id
    matching_target = "NETWORK"
    network_ids     = [unifi_network.network["not"].id]
  }

  destination = {
    zone_id         = data.unifi_firewall_zone.external.id
    matching_target = "ANY"
  }
}
