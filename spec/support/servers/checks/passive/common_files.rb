require 'sinatra'
require_relative '../check_server'

get( '/' ) {}

paths = current_check.filenames.map do |name|
    URI::DEFAULT_PARSER.unescape( "/#{name}" )
end

get '/*' do
    path = URI::DEFAULT_PARSER.unescape( request.path_info )
    pass if !paths.include?( path )
    path
end
