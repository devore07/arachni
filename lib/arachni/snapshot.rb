=begin
    Copyright 2010-2022 Ecsypno <http://www.ecsypno.com>

    This file is part of the Arachni Framework project and is subject to
    redistribution and commercial restrictions. Please see the Arachni Framework
    web site for more information on licensing and terms of use.
=end

require 'digest'
require 'fileutils'
require 'find'
require 'json'
require 'time'
require 'zip'

require_relative 'data'
require_relative 'state'

module Arachni

# Stores and provides access to the state of the system.
class Snapshot

    FORMAT                = 'arachni-snapshot'.freeze
    FORMAT_VERSION        = 1
    MANIFEST              = 'manifest.json'.freeze
    MAX_ENTRIES           = 4_096
    MAX_ENTRY_BYTES       = 16 * 1024 * 1024
    MAX_EXPANDED_BYTES    = 48 * 1024 * 1024
    MAX_ARCHIVE_BYTES     = 64 * 1024 * 1024
    MAX_MANIFEST_BYTES    = 1024 * 1024
    MAX_COMPRESSION_RATIO = 100

    class Error < Arachni::Error
        class InvalidFile < Error
        end
    end

class <<self

    def metadata
        runtime = Runtime.current if defined?( Runtime )
        runtime ? runtime.snapshot_metadata : @metadata
    end

    def metadata=( value )
        runtime = Runtime.current if defined?( Runtime )
        if runtime
            runtime.snapshot_metadata = value
        else
            @metadata = value
        end
    end

    def location
        runtime = Runtime.current if defined?( Runtime )
        runtime ? runtime.snapshot_location : @location
    end

    def location=( value )
        runtime = Runtime.current if defined?( Runtime )
        if runtime
            runtime.snapshot_location = value
        else
            @location = value
        end
    end

    def restored?
        !!location
    end

    def summary
        Support::Secrets.redact({
            data:  Data.statistics,
            state: State.statistics
        })
    end

    def dump( location )
        source    = get_temporary_directory
        temporary = atomic_temporary_path( location )

        Dir.mkdir source, 0700
        FileUtils.mkdir_p File.dirname( location )

        Support::SafeData.with_redaction do
            Data.dump( "#{source}/data/" )
            State.dump( "#{source}/state/" )
        end
        write_archive source, temporary, prepare_metadata

        File.rename temporary, location
        sync_directory File.dirname( location )
        location
    ensure
        FileUtils.rm_rf source if source
        FileUtils.rm_f temporary if temporary
    end

    def load( snapshot )
        directory = get_temporary_directory

        begin
            metadata = extract snapshot, directory
            Data.load( "#{directory}/data/" )
            State.load( "#{directory}/state/" )

            self.location = snapshot
            self.metadata = metadata
            self
        rescue Error::InvalidFile
            raise
        rescue => e
            invalid! snapshot, e.message
        ensure
            FileUtils.rm_rf directory
        end
    end

    def read_metadata( snapshot )
        validate_stream_names! snapshot
        Zip::File.open( snapshot ) do |archive|
            manifest = validate_archive! archive
            return decode_metadata( manifest )
        end
    rescue Error::InvalidFile
        raise
    rescue => e
        invalid! snapshot, e.message
    end

    private

    def prepare_metadata
        Support::Secrets.redact({
            timestamp: Time.now,
            version:   Arachni::VERSION,
            summary:   summary
        })
    end

    def get_temporary_directory
        "#{Options.paths.tmpdir}/Arachni_Snapshot_#{Utilities.generate_token}"
    end

    def atomic_temporary_path( location )
        "#{location}.tmp-#{Process.pid}-#{Utilities.generate_token}"
    end

    def write_archive( directory, archive, metadata )
        blobs = collect_blobs directory
        manifest = ::JSON.generate(
            'format'   => FORMAT,
            'version'  => FORMAT_VERSION,
            'metadata' => ::JSON.parse( Support::SafeData.dump( metadata ) ),
            'blobs'    => blobs.map do |blob|
                {
                    'path'   => blob[:path],
                    'size'   => blob[:size],
                    'sha256' => blob[:sha256]
                }
            end
        )
        fail Error::InvalidFile, 'Snapshot manifest exceeds size limit.' \
            if manifest.bytesize > MAX_MANIFEST_BYTES

        File.open(
            archive,
            File::WRONLY | File::CREAT | File::EXCL,
            0600
        ).close
        Zip::OutputStream.open( archive ) do |zip|
            zip.put_next_entry MANIFEST
            zip.write manifest

            blobs.each do |blob|
                zip.put_next_entry blob[:path]
                File.open( blob[:source], 'rb' ) do |file|
                    while (chunk = file.read( 16 * 1024 ))
                        zip.write chunk
                    end
                end
            end
        end

        File.open( archive, 'rb+' ) { |file| file.fsync }
        archive
    end

    def collect_blobs( directory )
        root  = File.expand_path( directory )
        files = []

        Find.find( root ) do |path|
            next if path == root
            stat = File.lstat path
            next if stat.directory?
            fail Error::InvalidFile, 'Snapshot source contains a non-file.' \
                if !stat.file?

            relative = path.sub( /\A#{Regexp.escape( root )}\/?/, '' )
            validate_path! relative, root
            fail Error::InvalidFile, 'Snapshot entry exceeds size limit.' \
                if stat.size > MAX_ENTRY_BYTES

            files << {
                path:   relative,
                source: path,
                size:   stat.size,
                sha256: Digest::SHA256.file( path ).hexdigest
            }
        end

        fail Error::InvalidFile, 'Snapshot exceeds entry count limit.' \
            if files.size > MAX_ENTRIES
        fail Error::InvalidFile, 'Snapshot exceeds expanded size limit.' \
            if files.sum { |file| file[:size] } > MAX_EXPANDED_BYTES

        files.sort_by { |file| file[:path] }
    end

    def extract( snapshot, directory )
        Dir.mkdir directory, 0700
        validate_stream_names! snapshot

        Zip::File.open( snapshot ) do |archive|
            manifest = validate_archive! archive
            blobs     = manifest['blobs'].each_with_object({}) do |blob, by_path|
                by_path[blob['path']] = blob
            end

            blobs.keys.sort.each do |name|
                entry       = archive.find_entry name
                destination = validate_path! name, directory
                FileUtils.mkdir_p File.dirname( destination ), mode: 0700

                digest = Digest::SHA256.new
                size   = 0
                File.open(
                    destination,
                    File::WRONLY | File::CREAT | File::EXCL,
                    0600
                ) do |file|
                    entry.get_input_stream do |input|
                        while (chunk = input.read( 16 * 1024 ))
                            size += chunk.bytesize
                            fail Error::InvalidFile,
                                 'Snapshot entry exceeds size limit.' \
                                if size > MAX_ENTRY_BYTES
                            digest.update chunk
                            file.write chunk
                        end
                    end
                    file.flush
                    file.fsync
                end

                expected = blobs.fetch name
                if size != expected['size'] || digest.hexdigest != expected['sha256']
                    fail Error::InvalidFile, 'Snapshot checksum verification failed.'
                end
            end

            decode_metadata manifest
        end
    rescue Error::InvalidFile
        raise
    rescue => e
        invalid! snapshot, e.message
    end

    def validate_archive!( archive )
        entries = archive.entries
        fail Error::InvalidFile, 'Snapshot exceeds entry count limit.' \
            if entries.size > MAX_ENTRIES + 1

        names = {}
        total = 0
        entries.each do |entry|
            validate_path! entry.name, '/'
            fail Error::InvalidFile, 'Snapshot contains duplicate entries.' \
                if names[entry.name]
            names[entry.name] = entry

            fail Error::InvalidFile, 'Snapshot contains a non-file entry.' \
                if entry.ftype != :file
            fail Error::InvalidFile, 'Snapshot entry exceeds size limit.' \
                if entry.size > MAX_ENTRY_BYTES

            total += entry.size
            fail Error::InvalidFile, 'Snapshot exceeds expanded size limit.' \
                if total > MAX_EXPANDED_BYTES + MAX_MANIFEST_BYTES

            compressed = entry.compressed_size
            ratio = entry.size.zero? ? 0 : entry.size.to_f / [compressed, 1].max
            fail Error::InvalidFile, 'Snapshot compression ratio exceeds limit.' \
                if ratio > MAX_COMPRESSION_RATIO
        end

        manifest_entry = names[MANIFEST]
        if !manifest_entry
            fail Error::InvalidFile,
                 'Legacy snapshot requires the disposable offline converter; ' \
                 'unsafe Ruby object deserialization is not supported.'
        end
        fail Error::InvalidFile, 'Snapshot manifest exceeds size limit.' \
            if manifest_entry.size > MAX_MANIFEST_BYTES

        manifest = parse_manifest read_entry( manifest_entry, MAX_MANIFEST_BYTES )
        expected = manifest['blobs'].map { |blob| blob['path'] }.sort
        actual   = (names.keys - [MANIFEST]).sort
        fail Error::InvalidFile, 'Snapshot manifest inventory does not match archive.' \
            if expected != actual

        manifest['blobs'].each do |blob|
            entry = names.fetch blob['path']
            fail Error::InvalidFile, 'Snapshot manifest size does not match entry.' \
                if entry.size != blob['size']
        end

        manifest
    end

    def validate_stream_names!( snapshot )
        stat = File.lstat snapshot
        fail Error::InvalidFile, 'Snapshot must be a regular file.' if !stat.file?
        fail Error::InvalidFile, 'Snapshot archive exceeds size limit.' \
            if stat.size > MAX_ARCHIVE_BYTES

        names = {}
        count = 0
        Zip::InputStream.open( snapshot ) do |stream|
            while (entry = stream.get_next_entry)
                count += 1
                fail Error::InvalidFile, 'Snapshot exceeds entry count limit.' \
                    if count > MAX_ENTRIES + 1
                validate_path! entry.name, '/'
                fail Error::InvalidFile, 'Snapshot contains duplicate entries.' \
                    if names[entry.name]
                names[entry.name] = true
            end
        end
    rescue Error::InvalidFile
        raise
    rescue => e
        invalid! snapshot, e.message
    end

    def parse_manifest( data )
        manifest = ::JSON.parse(
            data,
            create_additions: false,
            max_nesting:      Support::SafeData::MAX_DEPTH * 4
        )
        exact_keys! manifest, %w(format version metadata blobs)
        fail Error::InvalidFile, 'Unknown snapshot format.' \
            if manifest['format'] != FORMAT
        fail Error::InvalidFile, 'Unsupported snapshot version.' \
            if manifest['version'] != FORMAT_VERSION
        fail Error::InvalidFile, 'Malformed snapshot blob inventory.' \
            if !manifest['blobs'].is_a?( Array )
        fail Error::InvalidFile, 'Snapshot exceeds entry count limit.' \
            if manifest['blobs'].size > MAX_ENTRIES

        names = {}
        total = 0
        manifest['blobs'].each do |blob|
            exact_keys! blob, %w(path size sha256)
            path = blob['path']
            validate_path! path, '/'
            fail Error::InvalidFile, 'Snapshot manifest cannot list itself.' \
                if path == MANIFEST
            fail Error::InvalidFile, 'Snapshot contains duplicate entries.' \
                if names[path]
            names[path] = true

            size = blob['size']
            fail Error::InvalidFile, 'Malformed snapshot blob size.' \
                if !size.is_a?( Integer ) || size.negative? || size > MAX_ENTRY_BYTES
            total += size
            fail Error::InvalidFile, 'Snapshot exceeds expanded size limit.' \
                if total > MAX_EXPANDED_BYTES

            checksum = blob['sha256']
            fail Error::InvalidFile, 'Malformed snapshot checksum.' \
                if !checksum.is_a?( String ) || checksum !~ /\A[0-9a-f]{64}\z/
        end

        decode_metadata manifest
        manifest
    rescue Error::InvalidFile
        raise
    rescue ::JSON::ParserError, ::JSON::NestingError, Support::SafeData::Error
        raise Error::InvalidFile, 'Malformed snapshot manifest.'
    end

    def decode_metadata( manifest )
        metadata = Support::SafeData.load ::JSON.generate( manifest['metadata'] )
        exact_keys! metadata, [:timestamp, :version, :summary]
        fail Error::InvalidFile, 'Malformed snapshot metadata.' \
            if !metadata[:timestamp].is_a?( Time ) ||
                !metadata[:version].is_a?( String ) ||
                !metadata[:summary].is_a?( Hash )
        metadata
    rescue Error::InvalidFile
        raise
    rescue Support::SafeData::Error, ::JSON::GeneratorError
        raise Error::InvalidFile, 'Malformed snapshot metadata.'
    end

    def read_entry( entry, maximum )
        data = +''
        entry.get_input_stream do |input|
            while (chunk = input.read( 16 * 1024 ))
                data << chunk
                fail Error::InvalidFile, 'Snapshot manifest exceeds size limit.' \
                    if data.bytesize > maximum
            end
        end
        data
    end

    def validate_path!( name, root )
        if !name.is_a?( String ) || name.empty? || name.include?( "\0" ) ||
            name.include?( '\\' ) || name.start_with?( '/' ) ||
            name =~ /\A[A-Za-z]:/ ||
            name.split( '/' ).any? { |part| part.empty? || part == '.' || part == '..' }
            fail Error::InvalidFile, 'Snapshot contains an unsafe path.'
        end

        root      = File.expand_path root
        candidate = File.expand_path name, root
        prefix    = root == '/' ? '/' : "#{root}/"
        fail Error::InvalidFile, 'Snapshot path escapes extraction root.' \
            if !candidate.start_with?( prefix )
        candidate
    end

    def exact_keys!( hash, keys )
        fail Error::InvalidFile, 'Malformed snapshot object.' \
            if !hash.is_a?( Hash ) || hash.keys.sort_by(&:to_s) != keys.sort_by(&:to_s)
    end

    def sync_directory( directory )
        File.open( directory, 'r' ) { |file| file.fsync }
    rescue SystemCallError
        nil
    end

    def invalid!( snapshot, detail )
        detail = detail.to_s.lines.first.to_s.strip[0, 240]
        detail = 'corrupt or unsupported data' if detail.empty?
        raise Error::InvalidFile,
              "Invalid snapshot #{File.basename( snapshot.to_s )}: #{detail}"
    end

end

end
end
