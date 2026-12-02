module RSMP
  # Simple protocol wrapper for reading/writing RSMP framed messages.
  class Protocol
    # The observer's #observe method receives direction, message type (nil if unidentifiable),
    # JSON payload bytes and framed bytes once per read or successful write.
    def initialize(stream, traffic_observer: nil)
      @traffic_observer = traffic_observer
      @stream = stream
      @peeked = nil
    end

    def read_line
      if @peeked
        line = @peeked
        @peeked = nil
        line
      else
        read
      end
    end

    def peek_line
      @peeked ||= read
      @peeked
    end

    def write_lines(data)
      frame = data + RSMP::Proxy::WRAPPING_DELIMITER
      @stream.write(frame)
      result = @stream.flush
      observe(:sent, data, frame)
      result
    end

    protected

    def read
      line = @stream.gets(RSMP::Proxy::WRAPPING_DELIMITER)
      return nil unless line

      payload = line.chomp(RSMP::Proxy::WRAPPING_DELIMITER)
      observe(:received, payload, line)
      payload
    end

    def observe(direction, payload, frame)
      @traffic_observer&.observe(direction, message_type(payload), payload.bytesize, frame.bytesize)
    end

    def message_type(payload)
      attributes = JSON.parse(payload)
      type = attributes['type'] if attributes.is_a?(Hash)
      type if type.is_a?(String) && type.valid_encoding? && !type.empty?
    rescue JSON::ParserError
      nil
    end
  end
end
