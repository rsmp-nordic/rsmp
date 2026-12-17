# frozen_string_literal: true

# rsmp messages
module RSMP
  # Base RSMP message class used to represent parsed and built messages.
  class Message
    include MessageSxlCodec

    DEFAULT_ATTRIBUTES = { 'mType' => 'rSMsg' }.freeze

    attr_reader :now, :attributes, :out, :timestamp # this is an internal timestamp recording when we receive/send
    attr_accessor :json, :direction

    def self.make_m_id
      SecureRandom.uuid
    end

    def self.valid_m_id?(id)
      id.is_a?(String) && /\A[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/i.match?(id)
    end

    def self.acknowledge_before_version?(attributes, configured_version)
      return false unless attributes.is_a?(Hash) && valid_m_id?(attributes['mId'])
      return true if attributes['type'] == 'Version'

      legacy = Schema.normalize_core_version(configured_version)
      return false unless legacy && Gem::Version.new(legacy) < Gem::Version.new('3.1.4')

      type = attributes['type']
      attributes['mType'] == 'rSMsg' && type.is_a?(String) && !%w[MessageAck MessageNotAck].include?(type)
    end

    def self.parse_attributes(json)
      raise ArgumentError unless json

      JSON.parse json
    rescue JSON::ParserError
      raise InvalidPacket, bin_to_chars(json)
    end

    def self.build(attributes, json)
      validate_message_type attributes
      create_message_instance(attributes, :in).tap { |message| message.json = json }
    end

    def self.message_types
      {
        'MessageAck' => MessageAck,
        'MessageNotAck' => MessageNotAck,
        'Version' => Version,
        'ComponentList' => ComponentList,
        'AggregatedStatus' => AggregatedStatus,
        'AggregatedStatusRequest' => AggregatedStatusRequest,
        'Watchdog' => Watchdog,
        'CommandRequest' => CommandRequest,
        'CommandResponse' => CommandResponse,
        'StatusRequest' => StatusRequest,
        'StatusResponse' => StatusResponse,
        'StatusSubscribe' => StatusSubscribe,
        'StatusUnsubscribe' => StatusUnsubscribe,
        'StatusUpdate' => StatusUpdate
      }
    end

    def self.create_message_instance(attributes, direction = nil)
      type = attributes['type']
      return build_alarm(attributes, direction) if type == 'Alarm'

      klass = message_types[type] || Unknown
      klass.new(attributes, direction)
    end

    def self.build_alarm(attributes, direction = nil)
      case attributes['aSp']
      when /^Issue$/i
        AlarmIssue.new(attributes, direction)
      when /^Request$/i
        AlarmRequest.new(attributes, direction)
      when /^Acknowledge$/i
        if attributes['ack'] =~ /^acknowledged$/i
          AlarmAcknowledged.new(attributes, direction)
        else
          AlarmAcknowledge.new(attributes, direction)
        end
      when /^Suspend$/i
        if attributes['sS'] =~ /^suspended$/i
          AlarmSuspended.new(attributes, direction)
        elsif attributes['sS'] =~ /^notSuspended$/i
          AlarmResumed.new(attributes, direction)
        else
          AlarmSuspend.new(attributes, direction)
        end
      when /^Resume$/i
        AlarmResume.new(attributes, direction)
      else
        Alarm.new(attributes, direction)
      end
    end

    def inspect
      "#<#{self.class.name}:#{object_id} m_id: #{m_id_short}>"
    end

    def type
      @attributes['type']
    end

    def m_id
      @attributes['mId']
    end

    def self.shorten_m_id(m_id, length = 4)
      return unless m_id.is_a?(String)

      m_id[0..(length - 1)]
    end

    def m_id_short
      Message.shorten_m_id @attributes['mId']
    end

    # All Core versions use fixed-width UTC timestamps that sort chronologically.
    def wire_timestamp(key)
      value = attribute(key)
      unless value.is_a?(String) && value.match?(/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z\z/)
        raise InvalidMessage, "Invalid timestamp in #{key}"
      end

      -value
    end

    def attribute(key)
      unless @attributes.key? key # NOTE: that this is not the same as @attributes[key] when
        maybe = @attributes.find { |k, _v| k.downcase == key.downcase }
        raise MissingAttribute, "attribute '#{maybe.first}' should be named '#{key}'" if maybe

        raise MissingAttribute, "missing attribute '#{key}'"

      end
      @attributes[key]
    end

    def self.bin_to_chars(str)
      out = str.gsub(/[^[:print:]]/i, '.')
      max = 120
      if out.size <= max
        out
      else
        mid = ' ... '
        length = ((max - mid.size) / 2) - 1
        "#{out[0..length]} ... #{out[(-length - 1)..]}"
      end
    end

    def self.validate_message_type(attributes)
      validate_attributes_structure(attributes)
      validate_mtype_field(attributes)
      validate_type_field(attributes)
    end

    def self.validate_attributes_structure(attributes)
      raise MalformedMessage, "JSON must be a Hash, got #{attributes.class} " unless attributes.is_a?(Hash)
    end

    def self.validate_mtype_field(attributes)
      mtype = attributes['mType']
      raise MalformedMessage, "'mType' is missing" unless mtype
      raise MalformedMessage, "'mType' must be a String, got #{mtype.class}" unless mtype.is_a?(String)
      raise MalformedMessage, "'mType' must be 'rSMsg', got '#{mtype}'" unless mtype == 'rSMsg'
    end

    def self.validate_type_field(attributes)
      type = attributes['type']
      raise MalformedMessage, "'type' is missing" unless type
      raise MalformedMessage, "'type' must be a String, got #{type.class}" unless type.is_a?(String)
    end

    def initialize(attributes = {}, direction = nil)
      @timestamp = Time.now
      @direction = direction
      @attributes = copy_value(attributes)
      return if direction == :in

      @attributes = self.class::DEFAULT_ATTRIBUTES.transform_values(&:dup).merge!(@attributes)
      ensure_message_id
    end

    def ensure_message_id
      # if message id is empty, generate a new one
      @attributes['mId'] ||= Message.make_m_id
    end

    def validate(schemas)
      RSMP::Schema.validate attributes, schemas
    end

    def validate!(schemas)
      validation = validate(schemas)
      return self if validation.valid?

      err = SchemaError.new validation.message
      err.schemas = schemas
      raise err
    end

    def validate_type?
      @attributes['mType'] == 'rSMsg'
    end

    def validate_id?
      Message.valid_m_id?(@attributes['mId'])
    end

    # Without a schema selection, check the envelope against the latest Core.
    def valid?(schemas = nil)
      return validate(schemas).valid? if schemas

      Schema.validate_core(attributes, { core: Schema.latest_core_version }, {}).empty?
    end

    def generate_json
      # ensure compact format on all platforms
      options = {
        array_nl: nil,
        object_nl: nil,
        space_before: nil,
        space: nil
      }
      @json = JSON.generate @attributes, options
    end

    private

    def copy_value(value)
      case value
      when Hash then value.transform_values { |item| copy_value(item) }
      when Array then value.map { |item| copy_value(item) }
      else value.dup
      end
    end
  end

  # Represents a malformed message with invalid attributes.
  class Malformed < Message
    def initialize(attributes = {})
      super({})
      @attributes.clear
      @invalid_attributes = attributes
    end
  end

  # Version message, lists supported versions and SXL information.
  class Version < Message
    DEFAULT_ATTRIBUTES = Message::DEFAULT_ATTRIBUTES.merge('type' => 'Version').freeze

    def versions
      attribute('RSMP').map { |item| item['vers'] }
    end

    def step
      @attributes['step']
    end

    def request?
      step == 'Request'
    end

    def response?
      step == 'Response'
    end

    def sxls
      (@attributes['SXLS'] || []).map do |item|
        item.transform_keys(&:to_s)
      end
    end

    def site_ids
      attribute('siteId').map { |item| item['sId'] }
    end
  end

  # ComponentList message, lists site components and their component types.
  class ComponentList < Message
    DEFAULT_ATTRIBUTES = Message::DEFAULT_ATTRIBUTES.merge('type' => 'ComponentList').freeze
  end

  # Unknown message type wrapper.
  class Unknown < Message
  end

  # AggregatedStatus message type.
  class AggregatedStatus < Message
    DEFAULT_ATTRIBUTES = Message::DEFAULT_ATTRIBUTES.merge('type' => 'AggregatedStatus').freeze

    def status_bits(legacy_strings: false)
      bits = attribute('se')
      raise InvalidMessage, 'se must contain eight status bits' unless bits.is_a?(Array) && bits.size == 8

      values = legacy_strings ? { 'true' => true, 'false' => false } : { true => true, false => false }
      bits.map { |bit| values.fetch(bit) { raise InvalidMessage, "Invalid status bit #{bit.inspect}" } }
    end
  end

  # AggregatedStatusRequest message type.
  class AggregatedStatusRequest < Message
    DEFAULT_ATTRIBUTES = Message::DEFAULT_ATTRIBUTES.merge('type' => 'AggregatedStatusRequest').freeze
  end

  # Alarm base message type.
  class Alarm < Message
    DEFAULT_ATTRIBUTES = Message::DEFAULT_ATTRIBUTES.merge(
      'type' => 'Alarm', 'ntsOId' => '', 'xNId' => '', 'xACId' => '', 'xNACId' => ''
    ).freeze

    def differ?(from)
      %w[aSp aCId ack aS sS aTs cat pri].each do |key|
        return true if attribute(key).downcase != from.attribute(key).downcase
      end
      return true if attribute('rvs') != from.attribute('rvs')

      false
    end
  end

  # Alarm issue specialization.
  class AlarmIssue < Alarm
    DEFAULT_ATTRIBUTES = Alarm::DEFAULT_ATTRIBUTES.merge('aSp' => 'Issue').freeze
  end

  # Alarm request specialization.
  class AlarmRequest < Alarm
    DEFAULT_ATTRIBUTES = Alarm::DEFAULT_ATTRIBUTES.merge('aSp' => 'Request').freeze
  end

  # Alarm acknowledge message.
  class AlarmAcknowledge < Alarm
    DEFAULT_ATTRIBUTES = Alarm::DEFAULT_ATTRIBUTES.merge('aSp' => 'Acknowledge').freeze
  end

  # Alarm acknowledged (acknowledged state) message.
  class AlarmAcknowledged < Alarm
    DEFAULT_ATTRIBUTES = Alarm::DEFAULT_ATTRIBUTES.merge('aSp' => 'Acknowledge', 'ack' => 'Acknowledged').freeze
  end

  # Alarm suspend message.
  class AlarmSuspend < Alarm
    DEFAULT_ATTRIBUTES = Alarm::DEFAULT_ATTRIBUTES.merge('aSp' => 'Suspend').freeze
  end

  # Alarm suspended (suspended state) message.
  class AlarmSuspended < Alarm
    DEFAULT_ATTRIBUTES = Alarm::DEFAULT_ATTRIBUTES.merge('aSp' => 'Suspend', 'sS' => 'Suspended').freeze
  end

  # Alarm resume message.
  class AlarmResume < Alarm
    DEFAULT_ATTRIBUTES = Alarm::DEFAULT_ATTRIBUTES.merge('aSp' => 'Resume').freeze
  end

  # Alarm resumed (not suspended) message.
  class AlarmResumed < Alarm
    DEFAULT_ATTRIBUTES = Alarm::DEFAULT_ATTRIBUTES.merge('aSp' => 'Suspend', 'sS' => 'notSuspended').freeze
  end

  # Watchdog message type.
  class Watchdog < Message
    DEFAULT_ATTRIBUTES = Message::DEFAULT_ATTRIBUTES.merge('type' => 'Watchdog').freeze
  end

  # Base class for acking messages (MessageAck / MessageNotAck).
  class MessageAcking < Message
    attr_reader :original

    def self.build_from(message)
      new({
            'oMId' => message.attributes['mId']
          })
    end

    def original=(message)
      raise ArgumentError, 'original message is required' unless message

      @original = message
    end

    def validate_id?
      Message.valid_m_id?(@attributes['oMId'])
    end
  end

  # Acknowledgement for a received message.
  class MessageAck < MessageAcking
    DEFAULT_ATTRIBUTES = MessageAcking::DEFAULT_ATTRIBUTES.merge('type' => 'MessageAck').freeze

    def ensure_message_id
      # Ack and NotAck does not have a mId
    end
  end

  # Negative acknowledgement for a received message.
  class MessageNotAck < MessageAcking
    DEFAULT_ATTRIBUTES = MessageAcking::DEFAULT_ATTRIBUTES.merge(
      'type' => 'MessageNotAck', 'rea' => 'Unknown reason'
    ).freeze

    def ensure_message_id
      @attributes.delete('mId')
    end
  end

  # Command request message type.
  class CommandRequest < Message
    DEFAULT_ATTRIBUTES = Message::DEFAULT_ATTRIBUTES.merge('type' => 'CommandRequest').freeze
  end

  # Command response message type.
  class CommandResponse < Message
    DEFAULT_ATTRIBUTES = Message::DEFAULT_ATTRIBUTES.merge('type' => 'CommandResponse').freeze
  end

  # Status request message type.
  class StatusRequest < Message
    DEFAULT_ATTRIBUTES = Message::DEFAULT_ATTRIBUTES.merge('type' => 'StatusRequest').freeze
  end

  # Status response message type.
  class StatusResponse < Message
    DEFAULT_ATTRIBUTES = Message::DEFAULT_ATTRIBUTES.merge('type' => 'StatusResponse').freeze
  end

  # Status subscribe message type.
  class StatusSubscribe < Message
    DEFAULT_ATTRIBUTES = Message::DEFAULT_ATTRIBUTES.merge('type' => 'StatusSubscribe').freeze
  end

  # Status unsubscribe message type.
  class StatusUnsubscribe < Message
    DEFAULT_ATTRIBUTES = Message::DEFAULT_ATTRIBUTES.merge('type' => 'StatusUnsubscribe').freeze
  end

  # Status update message type.
  class StatusUpdate < Message
    DEFAULT_ATTRIBUTES = Message::DEFAULT_ATTRIBUTES.merge('type' => 'StatusUpdate').freeze
  end
end
