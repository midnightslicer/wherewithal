require "test_helper"
require "hearth_ui/reduced_motion"

# People who ask for less motion get fades. Anything new that moves needs a
# version for them, in the reduced-motion block at the end of application.css.
class ReducedMotionTest < ActiveSupport::TestCase
  test "everything that moves has a reduced-motion version" do
    problems = HearthUi::ReducedMotion.problems(Rails.root)
    assert_empty problems, problems.join("\n")
  end
end
