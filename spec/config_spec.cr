require "spec"
require "../src/virtual_switch"

describe VirtualSwitch::Config do
  it "reads the switches" do
    config = VirtualSwitch::Config.parse(<<-YAML)
      switch:
        - id: guests
          name: Guests staying
        - id: away
          name: Away
      YAML
    config.switches.map(&.id).should eq(["guests", "away"])
    config.switches.map(&.name).should eq(["Guests staying", "Away"])
    config.switches[0].unique_id.should_not eq(config.switches[1].unique_id)
  end

  it "identifies a switch by its ID, whatever its name" do
    first = VirtualSwitch::Config.parse(%({"switch": [{"id": "guests", "name": "Guests"}]}))
    renamed = VirtualSwitch::Config.parse(%({"switch": [{"id": "guests", "name": "Visitors"}]}))
    renamed.switches[0].unique_id.should eq(first.switches[0].unique_id)
  end

  it "accepts the example configuration" do
    VirtualSwitch::Config.parse(File.read("#{__DIR__}/../config.example.yaml")).switches.size.should eq(1)
  end

  it "rejects duplicate IDs, and allows duplicate names" do
    expect_raises(ArgumentError, /switch\[1\].id "guests" is already configured/) do
      VirtualSwitch::Config.parse(%({"switch": [{"id": "guests", "name": "A"}, {"id": "guests", "name": "B"}]}))
    end
    VirtualSwitch::Config.parse(%({"switch": [{"id": "a", "name": "Same"}, {"id": "b", "name": "Same"}]}))
  end

  it "rejects invalid IDs" do
    ["", "Guests", "has space", "x" * 33].each do |id|
      expect_raises(ArgumentError, /switch\[0\].id must be 1 to 32 lower case letters/) do
        VirtualSwitch::Config.parse({switch: [{id: id, name: "Guests"}]}.to_json)
      end
    end
  end

  it "rejects empty and overlong names" do
    [" ", "x" * 33].each do |name|
      expect_raises(ArgumentError, /switch\[0\].name must be nonempty and at most 32 bytes/) do
        VirtualSwitch::Config.parse({switch: [{id: "guests", name: name}]}.to_json)
      end
    end
  end

  it "rejects an empty list, missing settings and unknown settings" do
    expect_raises(ArgumentError, /at least one switch/) { VirtualSwitch::Config.parse(%({"switch": []})) }
    expect_raises(ArgumentError, /Invalid configuration/) { VirtualSwitch::Config.parse(%({"switch": [{"name": "Guests"}]})) }
    expect_raises(ArgumentError, /Invalid configuration/) { VirtualSwitch::Config.parse(%({"switch": [{"id": "guests"}]})) }
    expect_raises(ArgumentError, /Invalid configuration/) do
      VirtualSwitch::Config.parse(%({"switch": [{"id": "guests", "name": "Guests", "ip": "192.0.2.1"}]}))
    end
  end
end
