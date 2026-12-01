class Api::V1::CommGroupsController < ApplicationController
  skip_before_action :authenticate_user!
  include ActiveStorage::SetCurrent
  def index
    groups = CommGroup.all.order(name: :asc)
    render json: groups
  end
end
