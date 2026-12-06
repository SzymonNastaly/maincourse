require "test_helper"

class ActiveStorageDirectUploadsTest < ActionDispatch::IntegrationTest
  BLOB_PARAMS = {
    blob: {
      filename: "evil.txt",
      byte_size: 4,
      checksum: Digest::MD5.base64digest("test"),
      content_type: "text/plain"
    }
  }.freeze

  test "anonymous POST to /rails/active_storage/direct_uploads returns 404 and creates no blob" do
    assert_no_difference "ActiveStorage::Blob.count" do
      post "/rails/active_storage/direct_uploads", params: BLOB_PARAMS, as: :json
    end

    assert_response :not_found
  end

  test "anonymous POST to /avo/rails/active_storage/direct_uploads returns 404 and creates no blob" do
    assert_no_difference "ActiveStorage::Blob.count" do
      post "/avo/rails/active_storage/direct_uploads", params: BLOB_PARAMS, as: :json
    end

    assert_response :not_found
  end

  test "anonymous POST with valid CSRF token from /session/new returns 404 on both mounts" do
    previous_forgery_protection = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true

    get "/session/new"
    assert_response :success
    csrf_token = response.body[/name="csrf-token" content="([^"]+)"/, 1]
    assert_not_nil csrf_token

    headers = { "X-CSRF-Token" => csrf_token }

    assert_no_difference "ActiveStorage::Blob.count" do
      post "/rails/active_storage/direct_uploads", params: BLOB_PARAMS, headers: headers, as: :json
      assert_response :not_found

      post "/avo/rails/active_storage/direct_uploads", params: BLOB_PARAMS, headers: headers, as: :json
      assert_response :not_found
    end
  ensure
    ActionController::Base.allow_forgery_protection = previous_forgery_protection
  end

  test "signed-in user and admin POST to direct_uploads returns 404 on both mounts" do
    admin = users(:one)
    admin.update!(admin: true)
    sign_in_as admin

    assert_no_difference "ActiveStorage::Blob.count" do
      post "/rails/active_storage/direct_uploads", params: BLOB_PARAMS, as: :json
      assert_response :not_found

      post "/avo/rails/active_storage/direct_uploads", params: BLOB_PARAMS, as: :json
      assert_response :not_found
    end
  end

  test "active storage blob redirect routes continue to work" do
    blob = ActiveStorage::Blob.create_and_upload!(
      io: StringIO.new("hello"),
      filename: "hello.txt",
      content_type: "text/plain"
    )

    get rails_blob_path(blob, only_path: true)
    assert_response :redirect
  end
end
