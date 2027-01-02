require "rails_helper"

# The composer draws the frame of a story in the browser, and the worker makes the image that goes out.
# ⚠️ A difference between the two posts a crop that the owner did not see.
RSpec.describe "Story frame Ruby ↔ JavaScript contract" do
  it "puts each photo in the same place" do
    node = which_node
    skip "node is not installed" if node.nil?

    sizes = [ [ 3000, 4000 ], [ 4000, 3000 ], [ 1000, 1000 ], [ 1080, 1920 ], [ 900, 4000 ], [ 4000, 700 ], [ 320, 240 ] ]
    framings = [ [ 1, 0, 0 ], [ 1.4, 0.1, -0.2 ], [ 3, 5, -5 ], [ 0.2, -0.01, 0.3 ], [ 99, -0.4, 0.4 ] ]
    drafts = sizes.product(framings).map { |(width, height), (zoom, x, y)| { width:, height:, zoom:, x:, y: } }

    browser = run_javascript(node, libs: %w[story_frame], drafts: drafts,
                             imports: 'import { layout } from "./story_frame.mjs";', answer: "drafts.map(layout)")

    drafts.zip(browser).each do |draft, answer|
      frame = StoryImage::Frame.new(**draft)
      answer.each { |name, value| expect(frame.public_send(name)).to be_within(0.001).of(value), "#{name} of #{draft}" }
    end
  end
end
