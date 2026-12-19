module VirtualSwitch
  class SwitchConfig
    include YAML::Serializable
    include YAML::Serializable::Strict

    # Matter's limit for a NodeLabel
    MAX_NAME_BYTES = 32

    # Lower case letters, digits, '_' and '-'
    ID_FORMAT = /\A[a-z0-9_-]{1,32}\z/

    # What identifies the switch to Matter. It is never shown, so the name can
    # change and the entry can move without home apps seeing a new device.
    getter id : String
    getter name : String

    def unique_id : String
      Digest::SHA256.hexdigest(@id)[0, 32]
    end

    def validate(index : Int32) : Nil
      unless ID_FORMAT.matches?(@id)
        raise ArgumentError.new("switch[#{index}].id must be 1 to 32 lower case letters, digits, '_' or '-'")
      end
      if @name.strip.empty? || @name.bytesize > MAX_NAME_BYTES
        raise ArgumentError.new("switch[#{index}].name must be nonempty and at most #{MAX_NAME_BYTES} bytes")
      end
    end
  end

  class Config
    include YAML::Serializable
    include YAML::Serializable::Strict

    @[YAML::Field(key: "switch")]
    getter switches : Array(SwitchConfig)

    def self.parse(yaml : String) : Config
      config = from_yaml(yaml)
      config.validate
      config
    rescue error : YAML::ParseException
      raise ArgumentError.new("Invalid configuration: #{error.message}")
    end

    def validate : Nil
      raise ArgumentError.new("switch must list at least one switch") if @switches.empty?

      ids = Set(String).new
      @switches.each_with_index do |entry, index|
        entry.validate(index)
        raise ArgumentError.new("switch[#{index}].id #{entry.id.inspect} is already configured") unless ids.add?(entry.id)
      end
    end
  end
end
