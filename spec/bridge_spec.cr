require "spec"
require "../src/virtual_switch"

private alias Info = Matter::Cluster::BridgedDeviceBasicInformation
private alias OnOff = Matter::Cluster::OnOff
private alias Status = Matter::InteractionModel::Status

# Switches as `{id, name}` pairs
private def config_for(*switches : {String, String}) : VirtualSwitch::Config
  VirtualSwitch::Config.parse({switch: switches.map { |(id, name)| {id: id, name: name} }.to_a}.to_json)
end

private def bridge_for(config : VirtualSwitch::Config, storage : Matter::Storage::Backend = Matter::Storage::Memory.new) : VirtualSwitch::Bridge
  VirtualSwitch::Bridge.new(config, storage, port: 0, ip_addresses: [Socket::IPAddress.new("127.0.0.1", 0)])
end

private def switch_named(bridge : VirtualSwitch::Bridge, name : String) : {UInt16, OnOff}
  bridge.endpoint_ids.each do |id|
    endpoint = bridge.node.endpoint!(id)
    next unless endpoint.get_cluster(Info).try(&.node_label) == name
    return {id, endpoint.get_cluster!(OnOff)}
  end
  raise "no switch named #{name}"
end

private def turn_on(bridge : VirtualSwitch::Bridge, name : String) : UInt16
  id, switch = switch_named(bridge, name)
  bridge.with_protocol_lock { switch.invoke_command(OnOff::CMD_ON).should eq(Status.success) }
  id
end

private GUESTS = {"guests", "Guests"}
private AWAY   = {"away", "Away"}

describe VirtualSwitch::Bridge do
  it "bridges each switch as a reachable on/off plug" do
    bridge = bridge_for(config_for(GUESTS, AWAY))
    aggregator = bridge.node.endpoint!(1_u16)
    aggregator.device_types.map(&.device_type_id.id).should eq([Matter::DeviceType::AGGREGATOR])
    aggregator.descriptor.parts_list.should eq([2_u16, 3_u16])

    endpoint = bridge.node.endpoint!(2_u16)
    endpoint.parent_endpoint_id.should eq(1_u16)
    endpoint.device_types.map(&.device_type_id.id).should eq([
      Matter::DeviceType::ON_OFF_PLUG_IN_UNIT, Matter::DeviceType::BRIDGED_NODE,
    ])
    info = endpoint.get_cluster!(Info)
    info.node_label.should eq("Guests")
    info.reachable?.should be_true
  ensure
    bridge.try &.shutdown!
  end

  it "turns on, off and toggles from Matter commands" do
    bridge = bridge_for(config_for(GUESTS, AWAY))
    _, guests = switch_named(bridge, "Guests")
    _, away = switch_named(bridge, "Away")
    guests.on_off?.should be_false

    bridge.with_protocol_lock do
      guests.invoke_command(OnOff::CMD_ON).should eq(Status.success)
      guests.on_off?.should be_true
      away.on_off?.should be_false

      guests.invoke_command(OnOff::CMD_TOGGLE).should eq(Status.success)
      guests.on_off?.should be_false
      guests.invoke_command(OnOff::CMD_TOGGLE).should eq(Status.success)
      guests.on_off?.should be_true
      guests.invoke_command(OnOff::CMD_OFF).should eq(Status.success)
      guests.on_off?.should be_false
    end
  ensure
    bridge.try &.shutdown!
  end

  it "keeps each switch's state, endpoint and the pairing code across a restart" do
    path = File.tempname("virtual-switch", ".yml")
    storage = Matter::Storage::YamlFile.new(path)
    bridge = bridge_for(config_for(GUESTS, AWAY), storage)
    guests_id = turn_on(bridge, "Guests")
    away_id, _ = switch_named(bridge, "Away")
    pin = bridge.setup_pin
    bridge.shutdown!
    storage.close

    # the configuration is reordered too, endpoints follow the switch IDs
    storage = Matter::Storage::YamlFile.new(path)
    bridge = bridge_for(config_for(AWAY, GUESTS), storage)
    restored_id, restored = switch_named(bridge, "Guests")
    restored_id.should eq(guests_id)
    restored.on_off?.should be_true
    other_id, other = switch_named(bridge, "Away")
    other_id.should eq(away_id)
    other.on_off?.should be_false
    bridge.setup_pin.should eq(pin)
  ensure
    bridge.try &.shutdown!
    storage.try { |backend| backend.close if backend.open? }
    path.try { |file| File.delete?(file) }
  end

  it "has written a change to disk shortly after it happens, without a clean shutdown" do
    path = File.tempname("virtual-switch", ".yml")
    bridge = bridge_for(config_for(GUESTS), Matter::Storage::YamlFile.new(path))
    turn_on(bridge, "Guests")
    sleep Matter::Device::Persistence::SAVE_DEBOUNCE * 2

    # what a bridge started after a crash would read
    restarted = bridge_for(config_for(GUESTS), Matter::Storage::YamlFile.new(path))
    switch_named(restarted, "Guests")[1].on_off?.should be_true
  ensure
    restarted.try &.shutdown!
    bridge.try &.shutdown!
    path.try { |file| File.delete?(file) }
  end

  it "keeps a renamed switch as the same device, with its state" do
    storage = Matter::Storage::Memory.new
    bridge = bridge_for(config_for(GUESTS, AWAY), storage)
    guests_id = turn_on(bridge, "Guests")
    unique_id = bridge.node.endpoint!(guests_id).get_cluster!(Info).unique_id
    bridge.record_structure.should be_false
    bridge.shutdown!

    bridge = bridge_for(config_for({"guests", "Visitors"}, AWAY), storage)
    renamed_id, renamed = switch_named(bridge, "Visitors")
    renamed_id.should eq(guests_id)
    renamed.on_off?.should be_true
    bridge.node.endpoint!(renamed_id).get_cluster!(Info).unique_id.should eq(unique_id)
    expect_raises(Exception, /no switch named Guests/) { switch_named(bridge, "Guests") }
    # a new name isn't a new structure, controllers have nothing to read again
    bridge.record_structure.should be_false
  ensure
    bridge.try &.shutdown!
  end

  it "leaves the other switches alone when switches are added and removed" do
    storage = Matter::Storage::Memory.new
    holiday = {"holiday", "Holiday"}
    bridge = bridge_for(config_for(GUESTS, AWAY, holiday), storage)
    guests_id = turn_on(bridge, "Guests")
    away_id, _ = switch_named(bridge, "Away")
    holiday_id = turn_on(bridge, "Holiday")
    bridge.record_structure.should be_false
    bridge.shutdown!

    # the middle switch goes and two arrive, one of them ahead of the others
    bridge = bridge_for(config_for({"party", "Party"}, GUESTS, holiday, {"night", "Night"}), storage)
    switch_named(bridge, "Guests")[0].should eq(guests_id)
    switch_named(bridge, "Guests")[1].on_off?.should be_true
    switch_named(bridge, "Holiday")[0].should eq(holiday_id)
    switch_named(bridge, "Holiday")[1].on_off?.should be_true
    expect_raises(Exception, /no switch named Away/) { switch_named(bridge, "Away") }

    party_id, party = switch_named(bridge, "Party")
    night_id, night = switch_named(bridge, "Night")
    party.on_off?.should be_false
    night.on_off?.should be_false
    # a removed switch's endpoint isn't handed to a new one, a controller
    # would take the new switch for the old
    [party_id, night_id].should_not contain(away_id)
    bridge.record_structure.should be_true
    bridge.record_structure.should be_false
  ensure
    bridge.try &.shutdown!
  end

  it "starts a switch that was removed and added back as a new one, off" do
    storage = Matter::Storage::Memory.new
    bridge = bridge_for(config_for(GUESTS, AWAY), storage)
    turn_on(bridge, "Away")
    bridge.shutdown!
    bridge = bridge_for(config_for(GUESTS), storage)
    bridge.shutdown!

    bridge = bridge_for(config_for(GUESTS, AWAY), storage)
    switch_named(bridge, "Away")[1].on_off?.should be_false
  ensure
    bridge.try &.shutdown!
  end
end
