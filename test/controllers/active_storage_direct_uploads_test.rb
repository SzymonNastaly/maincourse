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

  test "direct upload endpoints return 404 for anonymous and admin requests without creating blobs" do
    assert_no_difference "ActiveStorage::Blob.count" do
      post "/rails/active_storage/direct_uploads", params: BLOB_PARAMS, as: :json
      assert_response :not_found

      post "/avo/rails/active_storage/direct_uploads", params: BLOB_PARAMS, as: :json
      assert_response :not_found

      admin = users(:one)
      admin.update!(admin: true)
      sign_in_as admin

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
