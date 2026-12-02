# Active Storage's own controller doesn't inherit ApplicationController, so it
# skips the login check.
class DirectUploadsController < ActiveStorage::DirectUploadsController
  before_action :authenticate_user!
end
