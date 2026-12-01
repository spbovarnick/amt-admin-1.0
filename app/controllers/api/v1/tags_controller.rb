class Api::V1::TagsController < ApplicationController
  skip_before_action :authenticate_user!
  include ActiveStorage::SetCurrent
  def index
    tags = ArchiveTag.all.order(name: :asc)
    render json: tags
  end
end
