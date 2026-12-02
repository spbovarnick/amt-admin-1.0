class Api::V1::CollectionsController < ApplicationController
  skip_before_action :authenticate_user!
  include ActiveStorage::SetCurrent
  def index
    collections = Collection.all.order(name: :asc)
    render json: collections
  end
end