require 'sinatra'
require_relative '../check_server'

get( '/' ) {}

paths = current_check.directories.map do |name|
    URI::DEFAULT_PARSER.unescape( "/#{name}/" ).squeeze( '/' )
end

get '/*' do
    path = URI::DEFAULT_PARSER.unescape( request.path_info )
    pass if !paths.include?( path )
    path
end
