class Api::V1::PeopleController < ApplicationController
  skip_before_action :authenticate_user!
  include ActiveStorage::SetCurrent
  def index
    people = Person.all.order(name: :asc)
    render json: people
  end
end
