# example_ruby_sinatra: one Sinatra page on Ruby 4.0, served by Puma as the site's own server.
require "openssl"
require "sinatra/base"

class Page < Sinatra::Base
  set :host_authorization, { permitted_hosts: [] }

  get "/" do
    content_type "text/plain"
    "example_ruby_sinatra: ok\n" \
      "Ruby #{RUBY_VERSION}, Sinatra #{Sinatra::VERSION}, Puma #{Puma::Const::VERSION}, " \
      "#{OpenSSL::OPENSSL_LIBRARY_VERSION}\n" \
      "host: #{request.host}, behind the web server: #{request.env.fetch("HTTP_X_FORWARDED_PROTO", "no")}\n"
  end
end

run Page
