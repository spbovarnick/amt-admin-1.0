# Active Storage's own controller doesn't inherit ApplicationController, so it
# skips the login check. config/routes.rb points the direct upload path here.
class DirectUploadsController < ActiveStorage::DirectUploadsController
  before_action :authenticate_user!
end
