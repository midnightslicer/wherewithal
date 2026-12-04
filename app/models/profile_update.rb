# Saves the profile form on the account page: name, colour and photo.
class ProfileUpdate
  PERMITTED = [ :first_name, :last_name, :color, :custom_color, :avatar, :remove_avatar ].freeze

  attr_reader :user

  def initialize(user, params:)
    @user = user
    @params = params
  end

  def save
    user.update(@params.require(:user).permit(*PERMITTED))
  end
end
