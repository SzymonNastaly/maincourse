require "test_helper"

class AuthorizationServer::ClientRegistrationTest < ActiveSupport::TestCase
  test "loopback? is true for localhost, 127.0.0.0/8 and ::1" do
    %w[http://localhost:3000/cb http://LOCALHOST/cb http://127.0.0.1:8080/cb http://127.8.9.1/cb http://[::1]:9000/cb].each do |uri|
      assert AuthorizationServer::ClientRegistration.loopback?(URI.parse(uri)), uri
    end
  end

  test "loopback? is false for every other host and for no host" do
    %w[http://localhost.evil.example/cb http://127.0.0.1.evil.example/cb http://192.168.1.10/cb http://[::2]/cb
       http://example.com/cb http:///cb mailto:someone@example.com].each do |uri|
      assert_not AuthorizationServer::ClientRegistration.loopback?(URI.parse(uri)), uri
    end
  end
end
