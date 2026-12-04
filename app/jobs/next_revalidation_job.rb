class NextRevalidationJob < ApplicationJob
  queue_as :high

  def perform(tags:, paths:)
    NextRevalidation::Publisher.call(tags: tags, paths: paths)
  end
end
