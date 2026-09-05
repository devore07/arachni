require 'sinatra'
require_relative '../check_server'

get '/' do
    s = <<-HTML
        <a href="/some_filename.php">Hit me</a>
    HTML

    current_check::IGNORE_EXTENSIONS.each do |extension|
        s << <<-HTML
            <a href="/some_media.#{extension}">Hit media</a>
        HTML
    end

    s
end

get( '/some_filename.php' ){}

current_check::IGNORE_EXTENSIONS.each do |extension|
    get( '/some_media.' + extension ){}
end

paths = current_check.formats.flat_map do |format|
    [format.gsub( '[name]', 'some_filename' ).gsub( '[extension]', 'php' )] +
        current_check::IGNORE_EXTENSIONS.map do |extension|
            format.gsub( '[name]', 'some_media' ).gsub( '[extension]', extension )
        end
end

get '/*' do
    path = URI::DEFAULT_PARSER.unescape( params[:splat].first )
    pass if !paths.include?( path )
    path
end
