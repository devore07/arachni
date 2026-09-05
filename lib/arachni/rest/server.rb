=begin
    Copyright 2010-2022 Ecsypno <http://www.ecsypno.com>

    This file is part of the Arachni Framework project and is subject to
    redistribution and commercial restrictions. Please see the Arachni Framework
    web site for more information on licensing and terms of use.
=end

require 'puma'
require 'puma/minissl'
require 'sinatra'
require 'sinatra/contrib'
require 'ipaddr'

module Arachni
module Rest

class Server < Sinatra::Base
    lib = Options.paths.lib
    require lib + 'processes'
    require lib + 'rest/server/instance_helpers'

    helpers InstanceHelpers

    use Rack::Deflater
    use Rack::Session::Pool

    set :environment, :production

    enable :logging

    VALID_REPORT_FORMATS = %w(json xml yaml html.zip)
    MAX_REQUEST_BYTES    = 64 * 1024
    MAX_CREDENTIAL_BYTES = 1024
    SCAN_OPTIONS = %w[
        url authorized_by checks platforms plugins no_fingerprinting
        audit browser_cluster http input policy scope session
    ].freeze

    before do
        protected!
        content_type :json
    end

    helpers do
        def protected!
            if !settings.respond_to?( :username )
                settings.set :username, nil
            end

            if !settings.respond_to?( :password )
                settings.set :password, nil
            end

            return if authorized?

            headers['WWW-Authenticate'] = 'Basic realm="Restricted Area"'
            halt 401, safe_json( error: 'Not authorized.' )
        end

        def authorized?
            return false if settings.username.to_s.empty? ||
                settings.password.to_s.empty?

            @auth ||= Rack::Auth::Basic::Request.new( request.env )
            @auth.provided? && @auth.basic? && @auth.credentials == [
                settings.username.to_s, settings.password.to_s
            ]
        end

        def fail_if_not_exists
            token = params[:id]

            return if exists? token

            halt 404, safe_json( error: 'Scan not found.' )
        end

        def safe_json( object )
            json Support::Secrets.redact( object )
        end

        def scan_options
            if request.content_length.to_i > MAX_REQUEST_BYTES
                halt 413, safe_json( error: 'Request body is too large.' )
            end

            request.body.rewind
            body = request.body.read( MAX_REQUEST_BYTES + 1 )
            if body.bytesize > MAX_REQUEST_BYTES
                halt 413, safe_json( error: 'Request body is too large.' )
            end

            options = ::JSON.parse(
                body,
                create_additions: false,
                max_nesting:      32
            )
            validate_scan_options! options
            Support::Secrets.protect options
        rescue ::JSON::ParserError
            halt 400, safe_json( error: 'Request body must be valid JSON.' )
        end

        def validate_scan_options!( options )
            if !options.is_a?( Hash )
                halt 400, safe_json( error: 'Scan options must be an object.' )
            end

            unknown = options.keys - SCAN_OPTIONS
            if unknown.any?
                halt 400, safe_json( error: 'Unknown scan option.' )
            end
            if !options.key?( 'url' )
                halt 400, safe_json( error: 'Scan URL is required.' )
            end

            candidate = Options.copy
            options.each do |name, value|
                if Options.group_classes.include?( name.to_sym )
                    validate_option_group! candidate.send( name ), value
                elsif !valid_direct_option?( name, value )
                    halt 400, safe_json( error: 'Invalid scan option.' )
                end
            end

            candidate.update options
            if candidate.validate.any?
                halt 400, safe_json( error: 'Invalid scan option.' )
            end

            true
        rescue Arachni::Error, ArgumentError, NoMethodError, TypeError
            halt 400, safe_json( error: 'Invalid scan option.' )
        end

        def validate_option_group!( group, value )
            if !value.is_a?( Hash ) ||
                value.keys.any? { |name| !group.respond_to?( "#{name}=" ) }
                halt 400, safe_json( error: 'Invalid scan option.' )
            end
        end

        def valid_direct_option?( name, value )
            case name
            when 'url'
                value.is_a?( String )
            when 'authorized_by'
                value.nil? || value.is_a?( String )
            when 'checks'
                value.is_a?( String ) ||
                    value.is_a?( Array ) && value.all? { |item| item.is_a?( String ) }
            when 'platforms'
                value.is_a?( Array ) && value.all? { |item| item.is_a?( String ) }
            when 'plugins'
                value.is_a?( Hash ) && value.all? do |plugin, settings|
                    plugin.is_a?( String ) && settings.is_a?( Hash )
                end
            when 'no_fingerprinting'
                value == true || value == false
            else
                false
            end
        end
    end

    not_found do
        safe_json error: 'Not found.'
    end

    error do
        safe_json error: 'Internal server error.'
    end

    # List scans.
    get '/scans' do
        safe_json instances.keys.inject({}){ |h, k| h.merge! k => {}}
    end

    # Create
    post '/scans' do
        options  = scan_options
        instance = nil

        begin
            instance = Processes::Instances.spawn( fork: false )
            instance.service.scan( options )
        rescue
            begin
                Processes::Instances.kill( instance.url ) if instance
            rescue
                nil
            end
            halt 500, safe_json( error: 'Scan could not be started.' )
        end

        instances[instance.token] = instance

        safe_json id: instance.token
    end

    # Progress
    get '/scans/:id' do
        fail_if_not_exists

        session[params[:id]] ||= {
            seen_issues:  [],
            seen_errors:  0,
            seen_sitemap: 0
        }

        data = scan_for( params[:id] ).progress(
            with:    [
                :issues,
                errors:  session[params[:id]][:seen_errors],
                sitemap: session[params[:id]][:seen_sitemap]
            ],
            without: [
                issues: session[params[:id]][:seen_issues]
            ]
        )

        data[:issues].each do |issue|
            session[params[:id]][:seen_issues] << issue['digest']
        end

        session[params[:id]][:seen_errors]  += data[:errors].size
        session[params[:id]][:seen_sitemap] += data[:sitemap].size

        safe_json data
    end

    get '/scans/:id/summary' do
        fail_if_not_exists

        safe_json scan_for( params[:id] ).progress
    end

    get '/scans/:id/report.afr' do
        fail_if_not_exists
        content_type 'application/octet-stream'
        scan_for( params[:id] ).native_report.to_afr
    end

    get '/scans/:id/report.html.zip' do
        fail_if_not_exists
        content_type 'zip'
        scan_for( params[:id] ).report_as( 'html' )
    end

    get '/scans/:id/report.?:format?' do
        fail_if_not_exists

        params[:format] ||= 'json'

        if !VALID_REPORT_FORMATS.include?( params[:format] )
            halt 400, safe_json( error: 'Invalid report format.' )
        end

        content_type params[:format]

        scan_for( params[:id] ).report_as( params[:format] )
    end

    put '/scans/:id/pause' do
        fail_if_not_exists

        safe_json scan_for( params[:id] ).pause
    end

    put '/scans/:id/resume' do
        fail_if_not_exists

        safe_json scan_for( params[:id] ).resume
    end

    # Abort/shutdown
    delete '/scans/:id' do
        fail_if_not_exists
        id = params[:id]

        instance = instances[id]
        instance.service.shutdown

        # Make sure.
        kill_instance( id )

        instances.delete( id ).close

        session.delete params[:id]

        safe_json nil
    end

    class <<self
        include Arachni::UI::Output

        def run!( options )
            options = options.merge(
                username: Support::Secrets.resolve( options[:username] ),
                password: Support::Secrets.resolve( options[:password] )
            )
            validate_configuration! options
            TrustedLocal.require! 'Legacy RPC-backed REST execution'

            set :username, options[:username]
            set :password, options[:password]

            server = Puma::Server.new(
                self, nil, min_threads: 0, max_threads: 16
            )

            ssl = false
            if options[:ssl_key] && options[:ssl_certificate]
                ctx = Puma::MiniSSL::Context.new

                ctx.key  = Support::Secrets.resolve( options[:ssl_key] )
                ctx.cert = options[:ssl_certificate]

                if options[:ssl_ca]
                    print_info 'CA provided, peer verification has been enabled.'

                    ctx.ca          = options[:ssl_ca]
                    ctx.verify_mode = Puma::MiniSSL::VERIFY_PEER |
                        Puma::MiniSSL::VERIFY_FAIL_IF_NO_PEER_CERT
                else
                    print_info 'CA missing, peer verification has been disabled.'
                end

                ssl = true
                server.binder.add_ssl_listener( options[:bind], options[:port], ctx )
            else
                ssl = false
                server.add_tcp_listener( options[:bind], options[:port] )
            end

            print_status "Listening on http#{'s' if ssl}://#{options[:bind]}:#{options[:port]}"

            begin
                server.run.join
            rescue Interrupt
                server.stop( true )
            end
        end

        def validate_configuration!( options )
            bind = options[:bind].to_s
            loopback = IPAddr.new( bind ).loopback? rescue false
            fail ArgumentError, 'REST must bind to a loopback address.' if !loopback

            %i[username password].each do |name|
                credential = options[name]
                if !credential.is_a?( String ) || credential.empty? ||
                    credential.bytesize > MAX_CREDENTIAL_BYTES
                    fail ArgumentError,
                         'REST requires bounded username and password authentication.'
                end
            end

            true
        end
    end

end

end
end
