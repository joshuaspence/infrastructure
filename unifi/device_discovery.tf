locals {
  device_discovery = [
    {
      name           = "DHCP"
      broadcast_port = 67
    },
    {
      name             = "Daikin Airbase"
      broadcast_port   = 30050
      destination_port = 30000
    },
    {
      name           = "TP-Link Kasa"
      broadcast_port = 9999
      source_port    = 9999
    },
    {
      name           = "Tuya"
      broadcast_port = 6667
    },
  ]
}

resource "unifi_firewall_group" "device_discovery_source" {
  name    = "Device Discovery (Source)"
  type    = "port-group"
  members = [for device_discovery in local.device_discovery : device_discovery.source_port if can(device_discovery.source_port)]
}

resource "unifi_firewall_group" "device_discovery_destination" {
  name    = "Device Discovery (Destination)"
  type    = "port-group"
  members = [for device_discovery in local.device_discovery : device_discovery.destination_port if can(device_discovery.destination_port)]
}

resource "unifi_firewall_policy" "device_discovery_source" {
  name     = "Allow device discovery (source)"
  action   = "ALLOW"
  protocol = "udp"

  source = {
    zone_id            = data.unifi_firewall_zone.internal.id
    matching_target    = "ANY"
    port_matching_type = "OBJECT"
    port_group_id      = unifi_firewall_group.device_discovery_source.id
  }

  destination = {
    zone_id         = data.unifi_firewall_zone.internal.id
    matching_target = "NETWORK"
    network_ids     = [unifi_network.network["trusted"].id]
  }
}

resource "unifi_firewall_policy" "device_discovery_destination" {
  name     = "Allow device discovery (destination)"
  action   = "ALLOW"
  protocol = "udp"

  source = {
    zone_id         = data.unifi_firewall_zone.internal.id
    matching_target = "ANY"
  }

  destination = {
    zone_id            = data.unifi_firewall_zone.internal.id
    matching_target    = "NETWORK"
    network_ids        = [unifi_network.network["trusted"].id]
    port_matching_type = "OBJECT"
    port_group_id      = unifi_firewall_group.device_discovery_destination.id
  }
}
