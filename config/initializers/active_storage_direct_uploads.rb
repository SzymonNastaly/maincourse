# Direct uploads are unused by this app. Disable ActiveStorage::DirectUploadsController
# completely so neither /rails/active_storage/direct_uploads nor Avo's
# /avo/rails/active_storage/direct_uploads can create blobs or mint presigned URLs.
module DisableActiveStorageDirectUploads
  def create
    head :not_found
  end

  private

  def disable_direct_uploads
    head :not_found
  end
end

Rails.application.config.to_prepare do
  unless ActiveStorage::DirectUploadsController < DisableActiveStorageDirectUploads
    ActiveStorage::DirectUploadsController.prepend(DisableActiveStorageDirectUploads)
    ActiveStorage::DirectUploadsController.prepend_before_action(:disable_direct_uploads)
  end
end
