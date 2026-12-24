# People's photos. Active Storage's own links redirect to an address that
# changes every few minutes, so every page asked for every face again; this
# answers with the picture itself, at an address that only changes with the
# photo. `private`: only the browser of the signed-in person who asked may
# keep it, never a shared cache, and signing out clears it
# (config/initializers/hearth_auth.rb).
#
# Inherits ActionController::Base directly: needing an account is all it
# checks, so a page of faces doesn't load everyone's budgets each time.
class PhotosController < ActionController::Base
  before_action :authenticate_user!

  def show
    blob = ActiveStorage::Blob.find_signed(params[:id])
    return head(:not_found) unless blob && SmallPhoto::TYPES.include?(blob.content_type) && blob.service.exist?(blob.key)

    http_cache_forever(public: false) { send_data blob.download, type: blob.content_type, disposition: "inline" }
  end
end
