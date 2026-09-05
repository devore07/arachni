=begin
    Copyright 2010-2022 Ecsypno <http://www.ecsypno.com>

    This file is part of the Arachni Framework project and is subject to
    redistribution and commercial restrictions. Please see the Arachni Framework
    web site for more information on licensing and terms of use.
=end

def reset_options
    Arachni::Support::Secrets.clear
    opts = Arachni::Options.instance
    opts.reset
    opts.rpc.server_address = '127.0.0.1'
    opts.browser_cluster.pool_size = 1

    opts.paths.plugins        = fixtures_path + 'plugins/'
    opts.paths.checks         = fixtures_path + 'checks/'
    opts.paths.fingerprinters = fixtures_path + 'fingerprinters/'
    opts.paths.logs           = "#{Dir.tmpdir}/arachni-spec-logs/"
    opts.snapshot.save_path   = "#{Dir.tmpdir}/"
    FileUtils.mkdir_p opts.paths.logs

    allow_test_server_targets opts

    opts
end

def allow_test_server_targets( options )
    options.policy.allowed_private_ranges = Addrinfo.
        getaddrinfo( Socket.gethostname, nil, :INET ).
        map { |address| "#{address.ip_address}/32" }.
        push( '0.0.0.0/32', '127.0.0.1/32' ).uniq

    options
end

def prepare_spec_context
    Arachni::UI::Output.reset_output_options
    reset_options
end

def cleanup_owned_processes
    Arachni::Processes::Instances.stop_all
    Arachni::Processes::Dispatchers.stop_all
    web_server_manager.stop_all
    Arachni::Processes::Manager.stop_all
end
