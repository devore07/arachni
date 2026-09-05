require 'sinatra'
require_relative '../check_server'

get '/' do
    <<-HTML
        <a href="/some_directory/">Hit me</a>
    HTML
end

get( '/some_directory/' ){}

paths = current_check.formats.map { |format| format.gsub( '[name]', 'some_directory' ) }
get '/*' do
    path = URI::DEFAULT_PARSER.unescape( params[:splat].first )
    pass if !paths.include?( path )
    path
end
