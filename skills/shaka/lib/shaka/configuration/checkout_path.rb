# frozen_string_literal: true

require_relative '../error'

module Shaka
  module Configuration
    # Refuses a per-machine file a branch could supply: one whose written or resolved path lies inside
    # the checkout under review. The home directory and links in it are the machine owner's to set.
    module CheckoutPath
      module_function

      def refuse_inside!(path, root)
        places = [File.expand_path(path), File.realpath(path)]
        checkouts = [File.expand_path(root), File.realpath(root)].uniq
        return unless places.any? { |place| checkouts.any? { |checkout| place.start_with?("#{checkout}/") } }

        raise Error, "#{path} resolves inside the checkout under review; move it out of the repository"
      end
    end
  end
end
