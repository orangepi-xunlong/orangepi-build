-- SPDX-License-Identifier: MIT

local device_info = require ("device-info-cache")
local capture_volume = 10 ^ (11 / 20)

SimpleEventHook {
  name = "device/opi5-capture-volume",
  after = { "device/find-best-routes", "device/apply-route-props" },
  before = { "device/apply-routes" },
  interests = {
    EventInterest {
      Constraint { "event.type", "=", "select-routes" },
    },
  },
  execute = function (event)
    local device = event:get_subject ()
    local name = device.properties["device.name"]
    if name ~= "alsa_card.platform-analog-sound" and name ~= "alsa_card.platform-sound" then
      return
    end

    local selected = event:get_data ("selected-routes")
    if not selected then
      return
    end

    local info = device_info:get_device_info (device)
    local routes = {}
    for id, value in pairs (selected) do
      local route = Json.Raw (value):parse ()
      local hardware = device_info.find_route_info (info, route)
      local props = route.props or {}
      if hardware and hardware.direction == "Input" and not props.channelVolumes then
        props.channelVolumes = Json.Array { capture_volume, capture_volume }
        if props.channelMap then
          props.channelMap = Json.Array (props.channelMap)
        end
        if props.iec958Codecs then
          props.iec958Codecs = Json.Array (props.iec958Codecs)
        end
        route.props = Json.Object (props)
        value = Json.Object (route):to_string ()
      end
      routes[id] = value
    end
    event:set_data ("selected-routes", routes)
  end,
}:register ()
