class ApplicationController < ActionController::Base
  before_action :authenticate_user!, unless: :devise_controller?

  protected

  def authorize_global_admin
      if !current_user.admin
          redirect_to archive_items_path
      end
  end

  
  include Pagy::Backend
end
