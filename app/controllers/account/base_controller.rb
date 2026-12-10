module Account
  class BaseController < ApplicationController
    before_action :authenticate_user!

    private

    def load_account_page
      @user = current_user
    end
  end
end
