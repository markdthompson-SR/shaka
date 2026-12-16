# frozen_string_literal: true

require_relative 'test_helper'
require 'shaka/branch_head/destination'

# A failed push is a definite rejection only when Git's porcelain says origin refused this exact ref; every other
# failure may have landed.
class BranchHeadPushFailureTest < Minitest::Test
  SHA = 'f' * 40

  def failure(row) = Shaka::BranchHead.push_failure(SHA, 'pi/fix', "To origin\n#{row}\nDone\n", 'error: failed')

  def test_a_rejection_of_the_branch_proves_the_push_did_not_land
    ["!\t#{SHA}:refs/heads/pi/fix\t[rejected] (stale info)",
     "!\t#{SHA}:refs/heads/pi/fix\t[remote rejected] (protected branch hook declined)"].each do |row|
      assert_instance_of Shaka::BranchHead::Rejected, failure(row), row
    end
  end

  # Git marks `[remote failure]` with `!` too, but origin may already have updated the ref.
  def test_a_remote_failure_or_another_ref_may_have_landed
    ["!\t#{SHA}:refs/heads/pi/fix\t[remote failure] (remote failed to report status)",
     "!\t#{SHA}:refs/heads/pi/fix-old\t[rejected] (stale info)",
     "!\t#{SHA}:refs/heads/other/pi/fix\t[remote rejected] (declined)", ''].each do |row|
      error = failure(row)

      assert_instance_of Shaka::Error, error, row
      assert_includes error.message, 'may have landed'
    end
  end
end
