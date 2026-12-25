module Api
  # Gives the nearest neighbors of each entry. The web build puts them into the static "You May
  # Also Like" section of each article. The order is the one part of that section that the build
  # cannot calculate, thus this endpoint returns the Contentful ids only, and not the data of a
  # card.
  #
  # It needs a bearer token, and the edge does not cache it, on purpose. The build gets it one
  # time, immediately after the publish that started the build. Thus a copy in the cache would be
  # wrong in the one condition that is important.
  class RelatedController < BaseController
    # The number of neighbors of each entry. The web build renders this number or fewer, thus the
    # two numbers do not need to agree.
    #
    # ⚠️ This is larger than the four cards that a section shows, and it needs to be. The build
    # removes from the related list each entry that the race-report section already holds, and the
    # two adjacent entries that the read-next section holds. Without the extra neighbors, that
    # dedup makes the section short.
    COUNT = RelatedInspector::FETCH_COUNT

    def show
      # ⚠️ Say it, and do not depend on the default of the edge for a path with no extension.
      response.headers["Cache-Control"] = "no-store"
      # ⚠️ `fresh`: the two caches of Articles can hold a list from before the publish that started
      # this build, and the new entry would then have no neighbors.
      render json: RelatedArticles.new(articles: Articles.new(fresh: true)).all(count: COUNT)
    end
  end
end
