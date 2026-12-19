module VirtualSwitch
  # Switches that exist only here. Each is a stock Matter OnOff cluster, which
  # the library stores with the bridge's Matter state whenever it changes and
  # restores at start up, so a switch keeps its state across restarts.
  class Bridge < Matter::Device
    AGGREGATOR_ENDPOINT   = 1_u16
    FIRST_SWITCH_ENDPOINT = AGGREGATOR_ENDPOINT + 1
    STORAGE_COLLECTION    = "virtual_switch"

    # Bump when a release changes the switch template's device types, clusters,
    # features or fixed attributes, so controllers read the bridge again
    STRUCTURE_REVISION = 1

    # Matter::Device has a Log of its own, which this class would otherwise use
    private Log = VirtualSwitch::Log

    private alias Info = Matter::Cluster::BridgedDeviceBasicInformation
    private alias OnOff = Matter::Cluster::OnOff
    private record Identity, discriminator : UInt16, pin : UInt32, unique_id : String

    endpoint AGGREGATOR_ENDPOINT, device_type: Matter::DeviceType::AGGREGATOR

    endpoint_template :switch,
      device_type: [Matter::DeviceType::ON_OFF_PLUG_IN_UNIT, Matter::DeviceType::BRIDGED_NODE],
      parameters: {name: String, unique_id: String} do
      cluster OnOff
      cluster Matter::Cluster::Identify
      cluster Matter::Cluster::Groups
      cluster Info, product_name: "Virtual Switch", node_label: name,
        unique_id: unique_id, reachable: true
    end

    @identity : Identity
    @bridge_storage : Matter::Storage::Backend
    @shutdown_started = Atomic(Bool).new(false)

    def initialize(config : Config, storage : Matter::Storage::Backend,
                   *, port : Int32 = DEFAULT_PORT, ip_addresses : Array(Socket::IPAddress)? = nil)
      storage.open
      @bridge_storage = storage
      @identity = load_identity(storage)
      super(storage, ip_addresses: ip_addresses, port: port)
      configure_switches(config.switches)
    end

    def device_name : String
      "Virtual Switch Bridge"
    end

    def primary_device_type_id : UInt32
      Matter::DeviceType::ROOT_NODE
    end

    def vendor_id : UInt16
      Matter::SetupPayload::TEST_VENDOR_ID_MINIMUM
    end

    def product_id : UInt16
      0xE004_u16
    end

    def software_version : UInt32
      SOFTWARE_VERSION
    end

    def software_version_string : String
      VERSION
    end

    def discriminator : UInt16
      @identity.discriminator
    end

    def setup_pin : UInt32
      @identity.pin
    end

    def unique_id : String
      @identity.unique_id
    end

    def running? : Bool
      @started
    end

    def shutdown! : Nil
      return if @shutdown_started.swap(true)
      super
    end

    protected def started_commissioning_mode : Nil
      payload = Matter::SetupPayload::QRCode.generate_qr_code(discriminator, setup_pin, vendor_id, product_id,
        capabilities: Matter::SetupPayload::QRCode::DiscoveryCapability::OnNetwork)
      puts "Matter QR payload: #{payload}"
      puts "Matter manual pairing code: #{Matter::SetupPayload.generate_manual_code(discriminator, setup_pin)}"
      STDOUT.flush
    end

    # Bumps ConfigurationVersion when the endpoints or their structure differ from
    # the last run. They're rebuilt from the configuration before the bridge
    # starts, when the library doesn't count changes itself. Returns true when it
    # bumped, a new bridge has nothing for controllers to read again.
    def record_structure : Bool
      fingerprint = "#{STRUCTURE_REVISION}:#{switch_endpoints.join(',')}"
      stored = @bridge_storage.read(STORAGE_COLLECTION, "structure").try { |record| record["fingerprint"]?.as?(String) }
      return false if stored == fingerprint

      basic_info.increase_configuration_version if stored
      @bridge_storage.write(STORAGE_COLLECTION, "structure", Matter::Storage::Document{"fingerprint" => fingerprint})
      !stored.nil?
    end

    protected def on_started : Nil
      if record_structure
        Log.info { "Bridge structure changed, ConfigurationVersion is now #{basic_info.configuration_version}" }
      end
    end

    # Every switch endpoint with the switch it belongs to, in endpoint order
    private def switch_endpoints : Array(String)
      endpoint_ids.sort.compact_map do |id|
        node.endpoint!(id).get_cluster(Info).try { |info| "#{id}=#{info.unique_id}" }
      end
    end

    # The library restores endpoints, with each switch's state, from storage.
    # Rebind them by the switch's ID, so a switch keeps its endpoint and state
    # when it is renamed or moved, or when other switches come and go.
    private def configure_switches(configs : Array(SwitchConfig)) : Nil
      configured = configs.to_h { |entry| {entry.unique_id, entry} }
      endpoint_ids.each do |id|
        endpoint = node.endpoint!(id)
        next unless info = endpoint.get_cluster(Info)

        if entry = configured.delete(info.unique_id)
          bind_switch(endpoint, info, entry)
        else
          remove_endpoint(id, notify_subscribers: false)
        end
      end

      configured.each_value do |entry|
        endpoint = add_endpoint(:switch, new_endpoint_id, parent_endpoint: AGGREGATOR_ENDPOINT,
          name: entry.name, unique_id: entry.unique_id)
        bind_switch(endpoint, endpoint.get_cluster!(Info), entry)
      end
    end

    # An endpoint number no switch has had before. The library reuses a removed
    # endpoint's number, and a controller would take a new switch on it for
    # the removed one, so the highest number handed out is stored.
    private def new_endpoint_id : UInt16
      stored = @bridge_storage.read(STORAGE_COLLECTION, "endpoints").try { |record| record["next"]?.as?(Int64) }
      id = {stored.try(&.to_u16) || FIRST_SWITCH_ENDPOINT, endpoint_ids.max + 1}.max
      @bridge_storage.write(STORAGE_COLLECTION, "endpoints", Matter::Storage::Document{"next" => id.to_i64 + 1})
      id
    end

    private def bind_switch(endpoint : Matter::Endpoint, info : Info, entry : SwitchConfig) : Nil
      info.node_label = entry.name
      switch = endpoint.get_cluster!(OnOff)
      description = "#{entry.id} #{entry.name.inspect} (Matter endpoint #{endpoint.endpoint_id.number})"
      switch.on_state_changed { |state| Log.info { "Switch #{description} turned #{state ? "on" : "off"}" } }
      Log.info { "Configured switch #{description}, currently #{switch.on_off? ? "on" : "off"}" }
    end

    private def load_identity(storage : Matter::Storage::Backend) : Identity
      if record = storage.read(STORAGE_COLLECTION, "identity")
        return Identity.new(record["discriminator"].as(Int64).to_u16, record["pin"].as(Int64).to_u32,
          record["unique_id"].as(String))
      end

      identity = Identity.new(Matter::SetupPayload.generate_random_discriminator,
        Matter::SetupPayload.generate_random_pin, Matter::SetupPayload.generate_unique_id)
      storage.write(STORAGE_COLLECTION, "identity", Matter::Storage::Document{
        "discriminator" => identity.discriminator.to_i64, "pin" => identity.pin.to_i64,
        "unique_id" => identity.unique_id,
      })
      identity
    end
  end
end
