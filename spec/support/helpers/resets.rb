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
    FileUtils.mkdir_p opts.paths.logs

    opts
end

def reset_all
    Arachni::UI::Output.reset_output_options
    Arachni::Framework.reset
    reset_options
    Arachni::HTTP::Client.reset
end

def cleanup_owned_processes
    Arachni::Processes::Instances.stop_all
    Arachni::Processes::Dispatchers.stop_all
    web_server_manager.stop_all
    Arachni::Processes::Manager.stop_all
end
