locals {
  # A port with a client uplink takes that client's network as its native VLAN, so the
  # VLAN comes from the port rather than from a per-client override. Ports with no
  # declared uplink are left alone -- this manages the ports we know about, not every
  # port on the device.
  #
  # The default network is excluded because the controller rejects an override on it.
  # That is decided from `var.networks`, which is what the network is meant to be, and
  # not from the network resource, so that a VLAN the provider fails to read back does
  # not quietly turn into an unmanaged port.
  access_point_port_network_ids = {
    for key, access_point in var.access_points : key => {
      for name, client in var.clients : client.uplink.port => unifi_network.network[client.uplink.network].id
      if try(client.uplink.access_point, null) == key
      && try(client.uplink.network, null) != null
      && try(var.networks[client.uplink.network].vlan, null) != null
    }
  }

  switch_port_network_ids = {
    for key, switch in var.switches : key => {
      for name, client in var.clients : client.uplink.port => unifi_network.network[client.uplink.network].id
      if try(client.uplink.switch, null) == key
      && try(client.uplink.network, null) != null
      && try(var.networks[client.uplink.network].vlan, null) != null
    }
  }

  # A port is limited to the tagged networks its client declares. Ports whose client declares none keep the controller's
  # tagging, which by default is every network.
  switch_port_tagged_network_ids = {
    for key, switch in var.switches : key => {
      for name, client in var.clients : client.uplink.port => [for network in client.uplink.tagged_networks : unifi_network.network[network].id]
      if try(client.uplink.switch, null) == key && length(try(client.uplink.tagged_networks, [])) > 0
    }
  }

  # A port carrying several networks to one host is where a relay or reflector can loop broadcasts back onto a network
  # they came from, so cap the broadcast and multicast packets the host can send.
  tagged_port_storm_control = {
    type  = "rate"
    bcast = { enabled = true, rate = 1000 }
    mcast = { enabled = true, rate = 1000 }
  }
}

resource "unifi_device" "access_point" {
  name = format("%s Access Point", title(replace(each.key, "_", " ")))
  mac  = each.value.mac

  dynamic "port_override" {
    for_each = {
      for idx in range(1, each.value.ports + 1) : idx => {
        name       = null
        network_id = lookup(local.access_point_port_network_ids[each.key], tostring(idx), null)
      }
    }

    content {
      name                  = port_override.value.name
      index                 = port_override.key
      native_networkconf_id = port_override.value.network_id
      setting_preference    = port_override.value.network_id != null ? "manual" : null
    }
  }

  for_each = var.access_points
}

resource "unifi_device" "switch" {
  name = each.value.name == null ? format("%s Switch", title(replace(each.key, "_", " "))) : each.value.name

  dynamic "port_override" {
    for_each = {
      for idx in range(1, each.value.ports + 1) : idx => {
        name              = try(each.value.port_overrides[idx].name, null)
        op_mode           = try(each.value.port_overrides[idx].op_mode, null)
        aggregate_members = try(each.value.port_overrides[idx].aggregate_members, null)
        network_id        = lookup(local.switch_port_network_ids[each.key], tostring(idx), null)
        tagged_ids        = lookup(local.switch_port_tagged_network_ids[each.key], tostring(idx), null)
      }
    }

    content {
      name                  = port_override.value.name
      index                 = port_override.key
      op_mode               = port_override.value.op_mode
      aggregate_members     = port_override.value.aggregate_members
      native_networkconf_id = port_override.value.network_id
      setting_preference    = port_override.value.network_id != null ? "manual" : null

      tagged_vlan_mgmt       = port_override.value.tagged_ids != null ? "custom" : null
      tagged_networkconf_ids = port_override.value.tagged_ids
      stormctrl              = port_override.value.tagged_ids != null ? local.tagged_port_storm_control : null
    }
  }

  for_each = var.switches
}
