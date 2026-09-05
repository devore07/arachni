require 'spec_helper'
require 'base64'
require 'stringio'
require 'zip'
require "#{Arachni::Options.paths.lib}/rpc/client/base"
require "#{Arachni::Options.paths.lib}/rpc/server/base"

describe Arachni::Support::Secrets do
    subject { described_class }

    let(:secret) { 'A4-Sentinel-Credential-9f40d8e2' }

    before do
        subject.clear
        reset_options
    end

    after do
        Arachni::Data.clear
        Arachni::State.clear
        subject.clear
        FileUtils.rm_f @snapshot if @snapshot
        FileUtils.rm_f @error_log if @error_log
        ENV.delete 'ARACHNI_TEST_UNTRACKED'
    end

    it 'uses restrictive opaque references and fails clearly when unavailable or expired' do
        reference = subject.reference secret
        path = File.join subject.root, "#{reference.fetch('$secret_ref')}.json"

        expect(reference.inspect).not_to include(secret)
        expect(File.stat( subject.root ).mode & 0777).to eq(0700)
        expect(File.stat( path ).mode & 0777).to eq(0600)
        expect(subject.resolve( reference )).to eq(secret)
        FileUtils.rm_f path
        expect {
            subject.resolve reference
        }.to raise_error(described_class::Error, /unavailable/)

        unavailable = { '$secret_ref' => '0' * 64 }
        expect {
            subject.resolve unavailable
        }.to raise_error(described_class::Error, /unavailable/)

        expired = subject.reference secret, expires_at: Time.now + 0.05
        expect(subject.resolve( expired )).to eq(secret)
        sleep 0.06
        expect {
            subject.resolve expired
        }.to raise_error(described_class::Error, /expired/)
    end

    it 'keeps HTTP credentials as references but injects their values at request execution' do
        Arachni::Options.url = 'http://example.test/'
        http = Arachni::Options.http
        http.authentication_username = 'scan-user'
        http.authentication_password = secret
        http.proxy_host               = 'proxy.internal'
        http.proxy_port               = 8080
        http.proxy_username           = 'proxy-user'
        http.proxy_password           = secret
        http.ssl_key_filepath         = "/tmp/#{secret}.pem"
        http.ssl_key_password         = secret
        http.cookies                  = { 'session' => secret }
        http.request_headers          = {
            'Authorization' => "Bearer #{secret}",
            'X-Evidence'    => 'safe'
        }
        Arachni::Options.datastore['username'] = 'rest-user'

        serialized = Arachni::Options.to_rpc_data
        expect(serialized.inspect).not_to include(secret)
        expect(serialized.inspect).not_to include('rest-user')
        expect(serialized['http']['authentication_password']).
            to include('$secret_ref')
        expect(serialized['http']['cookies']['session']).
            to include('$secret_ref')
        expect(serialized['http']['request_headers']['Authorization']).
            to include('$secret_ref')
        expect(serialized['http']['request_headers']['X-Evidence']).to eq('safe')
        expect(serialized['datastore']['username']).to include('$secret_ref')

        Arachni::Runtime.current.policy.resolver =
            ->( _ ) { ['93.184.216.34'] }
        direct_secret = 'Direct-Request-Credential-8b2d7a'
        request = Arachni::HTTP::Request.new(
            url:     'http://example.test/',
            headers: { 'Authorization' => "Bearer #{direct_secret}" },
            cookies: { session: direct_secret }
        )
        runtime = request.to_typhoeus.options
        expect(runtime[:userpwd]).to eq("scan-user:#{secret}")
        expect(runtime[:proxyuserpwd]).to eq("proxy-user:#{secret}")
        expect(runtime[:sslkey]).to eq("/tmp/#{secret}.pem")
        expect(runtime[:sslkeypasswd]).to eq(secret)
        expect(runtime[:headers]['Authorization']).to eq(
            "Bearer #{direct_secret}"
        )
        expect(runtime[:headers]['Cookie']).to include(direct_secret)
        expect(subject.redact( "reflected=#{direct_secret}" )).
            not_to include(direct_secret)

        Arachni::HTTP::Client.reset
        expect(Arachni::HTTP::Client.headers['Authorization']).
            to eq("Bearer #{secret}")
        expect(Arachni::HTTP::Client.cookies.map(&:value)).to include(secret)
    end

    it 'resolves RPC key paths and tokens only at their runtime constructors' do
        server_key = support_path + 'pems/server/key.pem'
        client_key = support_path + 'pems/client/key.pem'
        token      = subject.reference secret

        Arachni::Options.rpc.server_ssl_private_key = server_key
        Arachni::Options.rpc.client_ssl_private_key = client_key

        expect(Arachni::Options.to_rpc_data.inspect).not_to include(server_key)
        expect(Arachni::Options.to_rpc_data.inspect).not_to include(client_key)

        server = Arachni::RPC::Server::Base.new(Arachni::Options, token)
        client = Arachni::RPC::Client::Base.new(
            Arachni::Options, '127.0.0.1:7331', token
        )

        expect(server.instance_variable_get(:@opts)[:ssl_pkey]).to eq(server_key)
        expect(client.instance_variable_get(:@opts)[:ssl_pkey]).to eq(client_key)
        expect(server.instance_variable_get(:@token)).to eq(secret)
        expect(client.instance_variable_get(:@token)).to eq(secret)
        formatted = server.logger.formatter.call(
            'ERROR', Time.now, nil, "Authorization: Bearer #{secret}"
        )
        expect(formatted).not_to include(secret)
    end

    it 'removes case-varied, encoded, duplicate, and nested secrets without flattening evidence' do
        subject.remember secret
        encoded = Base64.strict_encode64 secret
        escaped = URI.encode_www_form_component secret
        data = {
            'AUTHORIZATION' => [
                "Bearer #{secret}",
                "Basic #{encoded}"
            ],
            'Cookie' => [
                "session=#{secret}",
                "session=#{escaped}"
            ],
            nested: {
                password: secret,
                safe:     'evidence'
            },
            cookies: [
                {
                    type:   :cookie,
                    url:    'https://example.test/',
                    inputs: { session: secret }
                }
            ],
            json:    %({"token":"#{secret}","safe":"evidence"}),
            query:   "https://example.test/?auth_token=#{escaped}&safe=evidence",
            form:    "password=#{secret}&safe=evidence",
            encoded: encoded,
            upper:   secret.upcase
        }

        redacted = subject.redact data
        output   = redacted.inspect

        expect(output).not_to include(secret)
        expect(output).not_to include(encoded)
        expect(output).not_to include(escaped)
        expect(output).not_to include(secret.upcase)
        expect(redacted['AUTHORIZATION'].size).to eq(2)
        expect(redacted['Cookie'].size).to eq(2)
        expect(redacted[:nested][:safe]).to eq('evidence')
        expect(redacted[:cookies].first[:type]).to eq(:cookie)
        expect(redacted[:cookies].first[:url]).to eq('https://example.test/')
        expect(redacted[:cookies].first[:inputs][:session]).to eq(
            Arachni::Support::Secrets::REDACTED
        )
        expect(redacted[:json]).to include('"safe":"evidence"')
        expect(JSON.parse( redacted[:json] )['token']).to eq(
            Arachni::Support::Secrets::REDACTED
        )
        expect(redacted[:query]).to include('safe=evidence')
        expect(redacted[:form]).to include('safe=evidence')
    end

    it 'does not mistake namespaced element classes for cookie headers' do
        class_name = 'Arachni::Element::Cookie::DOM'

        expect(subject.redact( class_name )).to eq(class_name)
        expect(subject.redact( 'Cookie: session=secret' )).
            to eq("Cookie: #{described_class::REDACTED}")
    end

    it 'keeps process handoffs, reports, snapshots, and CLI output free of the sentinel' do
        encoded_handoff = Arachni::Processes::Manager.instance.send(
            :encode_handoff,
            authentication_password: secret
        )
        handoff = Arachni::Support::SafeData.load(
            Base64.strict_decode64( encoded_handoff )
        )
        expect(encoded_handoff).not_to include(secret)
        expect(handoff.inspect).not_to include(secret)
        expect(subject.materialize( handoff )[:authentication_password]).
            to eq(secret)

        Arachni::Options.http.authentication_password = secret
        report = Arachni::Report.new(
            options: Arachni::Options,
            sitemap: { "https://example.test/?token=#{secret}" => 200 },
            plugins: { auth: { password: secret, evidence: 'kept' } },
            issues:  []
        )
        report_data = report.to_rpc_data.inspect
        expect(report_data).not_to include(secret)

        afr = report.to_afr
        summary_size = afr.byteslice( -4, 4 ).unpack( 'N' ).first
        stored_report = Arachni::RPC::Serializer.load(
            afr.byteslice( 0, afr.bytesize - summary_size - 4 )
        )
        expect(stored_report.inspect).not_to include(secret)

        Arachni::State.http.headers['Authorization'] = "Bearer #{secret}"
        Arachni::State.http.cookie_jar << Arachni::Element::Cookie.new(
            url:    'https://example.test/',
            inputs: { session: secret }
        )
        subject.remember secret
        @snapshot = "#{Arachni::Options.paths.tmpdir}/secret-redaction.afs"
        Arachni::Snapshot.dump @snapshot
        Zip::File.open( @snapshot ) do |archive|
            archive.each do |entry|
                expect(entry.get_input_stream.read).not_to include(secret)
            end
        end

        output = StringIO.new
        output.define_singleton_method( :tty? ) { false }
        printer = Object.new.extend Arachni::UI::Output
        printer.send(
            :print_color,
            '[*]',
            34,
            "Authorization: Bearer #{secret}",
            output,
            true
        )
        expect(output.string).not_to include(secret)
        expect(output.string).to include(Arachni::Support::Secrets::REDACTED)

        untracked = 'Untracked-Environment-Credential-0f1d2e'
        ENV['ARACHNI_TEST_UNTRACKED'] = untracked
        Arachni::UI::Output.reset_output_options
        printer.log_error 'diagnostic'
        @error_log = printer.error_logfile
        expect(IO.binread( @error_log )).not_to include(untracked)
        expect(File.stat( @error_log ).mode & 0777).to eq(0600)
    end
end
