require "test_helper"

class Recipes::SaveTest < ActiveSupport::TestCase
  setup do
    @user = users(:one)
    @cookbook = cookbooks(:one_personal)
  end

  test "uploads blob outside the database lock transaction" do
    baseline_transactions = ActiveRecord::Base.connection.open_transactions
    transactions_during_upload = nil
    original_upload = ActiveStorage::Blob.service.method(:upload)

    spy = ->(*args, **kwargs) do
      transactions_during_upload = ActiveRecord::Base.connection.open_transactions
      original_upload.call(*args, **kwargs)
    end

    recipe = ActiveStorage::Blob.service.stub(:upload, spy) do
      Recipes::Save.call(
        user: @user,
        cookbook: @cookbook,
        source: { type: "sample", key: "tomato-orzo-v1" },
        request_id: SecureRandom.uuid
      )
    end

    assert recipe.persisted?
    assert recipe.cover_image.attached?
    assert_equal baseline_transactions, transactions_during_upload,
      "Expected blob upload to happen outside user.with_lock transaction"
  end

  test "cleans up uploaded blob from storage when concurrent replay wins" do
    request_id = SecureRandom.uuid
    first = Recipes::Save.call(
      user: @user,
      cookbook: @cookbook,
      source: { type: "sample", key: "tomato-orzo-v1" },
      request_id: request_id
    )

    uploaded_keys = []
    deleted_keys = []
    original_upload = ActiveStorage::Blob.service.method(:upload)
    original_delete = ActiveStorage::Blob.service.method(:delete)

    upload_spy = ->(key, *args, **kwargs) do
      uploaded_keys << key
      original_upload.call(key, *args, **kwargs)
    end
    delete_spy = ->(key, *args, **kwargs) do
      deleted_keys << key
      original_delete.call(key, *args, **kwargs)
    end

    # Simulate a race where the initial unlocked lookup misses, upload happens,
    # and the locked lookup finds the already-created receipt.
    replayed = ActiveStorage::Blob.service.stub(:upload, upload_spy) do
      ActiveStorage::Blob.service.stub(:delete, delete_spy) do
        service = Recipes::Save.new(
          user: @user,
          cookbook: @cookbook,
          source: { type: "sample", key: "tomato-orzo-v1" },
          request_id: request_id
        )
        # Bypass the pre-lock short-circuit by invoking upload_and_persist_blob directly
        resolved = service.send(:resolve_source)
        blob = service.send(:build_blob, resolved)
        service.send(:upload_and_persist_blob, resolved, blob)
      end
    end

    assert_equal first.id, replayed.id
    assert_equal 1, uploaded_keys.size
    assert_includes deleted_keys, uploaded_keys.first
  end
end
