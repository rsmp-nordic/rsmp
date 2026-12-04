require 'digest'
require 'fileutils'
require 'sqlite3'

module RSMP
  # A durable FIFO owned by one simulated site and supervisor pair.
  class OutgoingBuffer
    include Enumerable

    Entry = Data.define(:id, :message)

    def self.default_directory
      ENV.fetch('RSMP_BUFFER_DIRECTORY') do
        File.join(ENV.fetch('XDG_STATE_HOME') { File.join(Dir.home, '.local', 'state') }, 'rsmp', 'buffers')
      end
    end

    def initialize(directory:, peer:, limit:)
      @limit = limit
      @path = if directory == ':memory:'
                directory
              else
                File.join(directory, "#{Digest::SHA256.hexdigest(JSON.generate(peer))}.sqlite3")
              end
    end

    def store(message)
      db = database
      dropped = []
      db.transaction do
        db.execute('INSERT INTO messages (payload) VALUES (?)', [JSON.generate(message.attributes)])
        excess = size - @limit
        if excess.positive?
          dropped = db.execute('SELECT id, payload FROM messages ORDER BY id LIMIT ?', [excess])
          db.execute('DELETE FROM messages WHERE id <= ?', [dropped.last.first])
        end
      end
      dropped.map { |_id, payload| decode(payload) }
    end

    def push(*messages)
      messages.each { |message| store(message) }
      self
    end
    alias << push
    alias append push

    def first_entry
      row = existing_database&.get_first_row('SELECT id, payload FROM messages ORDER BY id LIMIT 1')
      Entry.new(row.first, decode(row.last)) if row
    end

    def each
      return enum_for(__method__) unless block_given?

      rows = existing_database&.execute('SELECT payload FROM messages ORDER BY id') || []
      rows.each { |payload,| yield decode(payload) }
      self
    end

    def ==(other)
      equal?(other) || (other.is_a?(Array) && to_a == other)
    end

    alias to_ary to_a

    def empty?
      size.zero?
    end

    def size
      existing_database&.get_first_value('SELECT count(*) FROM messages') || 0
    end

    def remove(id)
      database.execute('DELETE FROM messages WHERE id = ?', [id])
    end

    def clear
      existing_database&.execute('DELETE FROM messages')
    end

    def close
      @database&.close
      @database = nil
    end

    private

    def decode(payload)
      Message.create_message_instance(JSON.parse(payload))
    end

    def existing_database
      @database || (database if File.file?(@path))
    end

    def database
      @database ||= open_database
    end

    def open_database
      FileUtils.mkdir_p(File.dirname(@path), mode: 0o700) unless @path == ':memory:'
      db = SQLite3::Database.new(@path)
      db.execute('PRAGMA locking_mode = EXCLUSIVE')
      db.execute('PRAGMA synchronous = EXTRA')
      db.execute('PRAGMA fullfsync = ON')
      db.transaction(:exclusive) do
        db.execute('CREATE TABLE IF NOT EXISTS messages (id INTEGER PRIMARY KEY AUTOINCREMENT, payload TEXT NOT NULL)')
      end
      db
    rescue SQLite3::BusyException
      db&.close
      raise ConfigurationError, "Another site owns the message buffer at #{@path}"
    rescue SQLite3::Exception
      db&.close
      raise
    end
  end
end
