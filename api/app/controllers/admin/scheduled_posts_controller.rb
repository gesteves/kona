module Admin
  # The two actions of a scheduled post or story, from the Home page: post it now, or cancel it. The
  # page asks for a confirmation of both.
  class ScheduledPostsController < BaseController
    # POST /social/scheduled/:id
    def create
      respond(post&.post_now) { t("admin.scheduled_posts.flash.sent", networks: post.networks.to_sentence) }
    end

    # DELETE /social/scheduled/:id
    def destroy
      respond(post&.cancel) { t("admin.scheduled_posts.flash.#{post.story? ? "story" : "post"}_canceled") }
    end

    private

    # @return [ScheduledPost, nil]
    def post
      return @post if defined?(@post)

      @post = ScheduledPost.find(params[:id])
    end

    # @param done [Boolean, nil] False or nil when the post was already gone.
    # @yieldreturn [String] The words of the toast.
    def respond(done)
      message = done ? { notice: yield } : { alert: t("admin.scheduled_posts.flash.gone") }
      redirect_to root_path, status: :see_other, **message
    end
  end
end
