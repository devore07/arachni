require 'spec_helper'

describe Arachni::Snapshot do
    subject { described_class }

    let(:dump_archive) do
        @dump_archive =
            "#{Arachni::Options.paths.tmpdir}/snapshot-#{Arachni::Utilities.generate_token}.afs"
    end

    after do
        subject.reset
        Arachni::Data.clear
        Arachni::State.clear
        reset_options
        FileUtils.rm_f @dump_archive if @dump_archive
        FileUtils.rm_f @replacement_archive if @replacement_archive
    end

    describe '.summary' do
        it 'includes system data and state statistics' do
            expect(subject.summary).to eq(
                data:  Arachni::Data.statistics,
                state: Arachni::State.statistics
            )
        end
    end

    describe '.dump and .load' do
        it 'round-trips characterized state without Marshal loading' do
            page = Factory[:page]
            Arachni::Data.framework.push_to_page_queue page
            Arachni::Data.session.configuration[:stuff] = [1]
            Arachni::State.http.headers['X-Stuff'] = 'value'

            subject.dump dump_archive
            Arachni::Data.clear
            Arachni::State.clear
            subject.load dump_archive

            safe_page = Arachni::Page.from_rpc_data(
                Arachni::Support::Secrets.redact(
                    Arachni::RPC::Serializer.rpc_data( page )
                )
            )
            expect(Arachni::Data.framework.page_queue.pop).to eq(safe_page)
            expect(Arachni::Data.session.configuration).to eq(stuff: [1])
            expect(Arachni::State.http.headers['X-Stuff']).to eq('value')

            persistence = [
                'lib/arachni/snapshot.rb',
                *Dir["#{Arachni::Options.paths.root}/lib/arachni/{data,state}/**/*.rb"]
            ]
            persistence.each do |file|
                file = "#{Arachni::Options.paths.root}/#{file}" if !file.start_with?( '/' )
                expect(IO.read( file )).not_to include('Marshal.load')
            end
        end

        it 'sets metadata and location only after a successful load' do
            subject.dump dump_archive
            subject.load dump_archive

            expect(subject).to be_restored
            expect(subject.location).to eq(dump_archive)
            expect(subject.metadata).to eq(subject.read_metadata( dump_archive ))
        end

        it 'stores a versioned manifest with checksummed blobs' do
            subject.dump dump_archive

            Zip::File.open( dump_archive ) do |archive|
                manifest = JSON.parse(
                    archive.find_entry( described_class::MANIFEST ).
                        get_input_stream.read
                )
                expect(manifest['format']).to eq(described_class::FORMAT)
                expect(manifest['version']).to eq(described_class::FORMAT_VERSION)
                expect(manifest['blobs']).not_to be_empty
                expect(manifest['blobs']).to all include('path', 'size', 'sha256')
            end
        end

        it 'does not replace the last valid snapshot after a partial write' do
            subject.dump dump_archive
            previous = IO.binread dump_archive

            allow(subject).to receive(:write_archive) do |_, path, _|
                IO.binwrite path, 'partial'
                raise 'interrupted'
            end

            expect {
                subject.dump dump_archive
            }.to raise_error RuntimeError, /interrupted/
            expect(IO.binread( dump_archive )).to eq(previous)
        end
    end

    describe '.read_metadata' do
        it 'returns typed timestamp, version, and summary data' do
            subject.dump dump_archive
            metadata = subject.read_metadata dump_archive

            expect(metadata[:timestamp]).to be_kind_of Time
            expect(metadata[:version]).to eq(Arachni::VERSION)
            expect(metadata[:summary]).to eq(subject.summary)
        end
    end

    describe 'fail-closed archive validation' do
        it 'rejects unknown snapshot and data versions/types' do
            subject.dump dump_archive
            rewrite_manifest { |manifest| manifest['version'] += 1 }
            expect {
                subject.load dump_archive
            }.to raise_error described_class::Error::InvalidFile, /Unsupported snapshot version/

            subject.dump dump_archive
            rewrite_manifest do |manifest|
                manifest['metadata']['data'] = {
                    '$type' => 'object',
                    'data'  => 'unsafe'
                }
            end
            expect {
                subject.load dump_archive
            }.to raise_error described_class::Error::InvalidFile, /Malformed snapshot/
        end

        it 'rejects truncation and checksum corruption' do
            subject.dump dump_archive
            File.truncate dump_archive, File.size( dump_archive ) / 2
            expect {
                subject.load dump_archive
            }.to raise_error described_class::Error::InvalidFile

            subject.dump dump_archive
            rewrite_archive do |entries|
                name = (entries.keys - [described_class::MANIFEST]).first
                entries[name] = entries[name].sub( /./m, 'x' )
            end
            expect {
                subject.load dump_archive
            }.to raise_error described_class::Error::InvalidFile, /checksum/
        end

        it 'rejects traversal and absolute paths without writing them' do
            outside = File.expand_path(
                "../snapshot-escape-#{Arachni::Utilities.generate_token}",
                Arachni::Options.paths.tmpdir
            )

            write_archive_entry "../#{File.basename( outside )}", 'escape'
            expect {
                subject.load dump_archive
            }.to raise_error described_class::Error::InvalidFile, /unsafe path/
            expect(File.exist?( outside )).to be_falsey

            write_raw_entry_name '/tmp/arachni-snapshot-absolute', 'escape'
            expect {
                subject.load dump_archive
            }.to raise_error described_class::Error::InvalidFile, /unsafe path/
            expect(File.exist?( '/tmp/arachni-snapshot-absolute' )).to be_falsey
        ensure
            FileUtils.rm_f outside if outside
        end

        it 'rejects symlinks and duplicate names' do
            write_archive_entry 'link', 'target'
            mark_first_entry_as_symlink
            expect {
                subject.load dump_archive
            }.to raise_error described_class::Error::InvalidFile, /non-file/

            write_duplicate_entries
            expect {
                subject.load dump_archive
            }.to raise_error described_class::Error::InvalidFile, /duplicate/
        end

        it 'rejects excessive entry size, count, and compression ratio' do
            write_archive_entry(
                'large',
                'x' * (described_class::MAX_ENTRY_BYTES + 1)
            )
            expect {
                subject.load dump_archive
            }.to raise_error described_class::Error::InvalidFile, /entry exceeds size/

            Zip::OutputStream.open( dump_archive ) do |zip|
                (described_class::MAX_ENTRIES + 2).times do |i|
                    zip.put_next_entry "entry-#{i}"
                end
            end
            expect {
                subject.load dump_archive
            }.to raise_error described_class::Error::InvalidFile, /entry count/

            write_archive_entry 'bomb', "\0" * (1024 * 1024)
            expect {
                subject.load dump_archive
            }.to raise_error described_class::Error::InvalidFile, /compression ratio/
        end

        it 'rejects legacy snapshots with a bounded converter diagnostic' do
            write_archive_entry 'data/session/configuration', 'legacy'
            expect {
                subject.load dump_archive
            }.to raise_error(
                described_class::Error::InvalidFile,
                /disposable offline converter.*deserialization/
            )
        end
    end

    def write_archive_entry( entry, data )
        Zip::OutputStream.open( dump_archive ) do |zip|
            zip.put_next_entry entry
            zip.write data
        end
    end

    def write_raw_entry_name( name, data )
        safe_name = 'x' * name.bytesize
        write_archive_entry safe_name, data
        bytes = IO.binread dump_archive
        expect(bytes.scan( safe_name ).size).to eq(2)
        IO.binwrite dump_archive, bytes.gsub( safe_name, name )
    end

    def mark_first_entry_as_symlink
        bytes  = IO.binread dump_archive
        offset = bytes.index( "PK\x01\x02".b )
        expect(offset).not_to be_nil
        bytes[offset + 4, 2]  = [0x0314].pack( 'v' )
        bytes[offset + 38, 4] = [0120777 << 16].pack( 'V' )
        IO.binwrite dump_archive, bytes
    end

    def write_duplicate_entries
        first  = 'duplicate-a'
        second = 'duplicate-b'
        Zip::OutputStream.open( dump_archive ) do |zip|
            [first, second].each do |name|
                zip.put_next_entry name
                zip.write 'value'
            end
        end

        bytes = IO.binread dump_archive
        expect(bytes.scan( second ).size).to eq(2)
        IO.binwrite dump_archive, bytes.gsub( second, first )
    end

    def rewrite_manifest( &block )
        rewrite_archive do |entries|
            manifest = JSON.parse entries.fetch( described_class::MANIFEST )
            block.call manifest
            entries[described_class::MANIFEST] = JSON.generate manifest
        end
    end

    def rewrite_archive
        entries = {}
        Zip::File.open( dump_archive ) do |archive|
            archive.each do |entry|
                entries[entry.name] = entry.get_input_stream.read
            end
        end
        yield entries

        @replacement_archive = "#{dump_archive}.replacement"
        Zip::OutputStream.open( @replacement_archive ) do |zip|
            entries.each do |name, data|
                zip.put_next_entry name
                zip.write data
            end
        end
        File.rename @replacement_archive, dump_archive
        @replacement_archive = nil
    end
end
