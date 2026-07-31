require 'base64'
require 'arachni'

include Arachni

def decode_handoff( encoded )
    Support::Secrets.materialize(
        Support::SafeData.load( Base64.strict_decode64( encoded.to_s ) )
    )
rescue
    fail 'Invalid process handoff.'
end

$options = decode_handoff ARGV.pop

Options.update decode_handoff( ENV.delete( 'arachni_options' ) )

def ppid
    $options[:ppid]
end

def parent_alive?
    # Windows is not big on POSIX so try it its own way if possible.
    if Gem.win_platform?
        begin
            alive = false
            wmi = WIN32OLE.connect( 'winmgmts://' )
            processes = wmi.ExecQuery( "select ProcessId from win32_process where ProcessID='#{ppid}'")
            processes.each do |proc|
                proc.ole_free
                alive = true
            end
            processes.ole_free
            wmi.ole_free

            return alive
        rescue WIN32OLERuntimeError
        end
    end

    !!(Process.kill( 0, ppid ) rescue false)
end

def puts_stderr( str )
    return if $stderr.closed?

    $stderr.puts str
rescue
end

load ARGV.pop
