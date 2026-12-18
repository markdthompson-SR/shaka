# frozen_string_literal: true

module Shaka
  module Install
    # Pure JSON-document adapters for each host's SessionStart hook configuration.
    module SessionHookFormat
      # Claude Code stores SessionStart hook groups under `hooks.SessionStart` in ~/.claude/settings.json.
      class Claude
        MATCHER = 'startup'

        def path = '.claude/settings.json'
        def label = 'Claude Code'
        def subject = 'Claude Code settings'
        def shape_error = 'do not hold a JSON object with a hooks object'

        def valid?(settings)
          return false unless settings.is_a?(Hash)

          hooks = settings['hooks']
          hooks.nil? || (hooks.is_a?(Hash) && (hooks['SessionStart'].nil? || hooks['SessionStart'].is_a?(Array)))
        end

        def owned_commands(settings, owned)
          groups(settings).flat_map { |group| group_hooks(group).select(&owned) }.map { it['command'] }
        end

        # What the installer leaves: one Shaka hook, running this command, under the matcher it writes. Under
        # another matcher alone, a new chat would get no reminder.
        def installed?(settings, owned, command)
          owned_commands(settings, owned) == [command] &&
            groups(settings).any? { |group| group_hooks(group).any?(&owned) && group['matcher'] == MATCHER }
        end

        def remove_owned(settings, owned)
          return if owned_commands(settings, owned).empty?

          kept = groups(settings).filter_map { |group| prune_group(group, owned) }
          replace_groups(settings, kept)
        end

        def add(settings, command)
          hooks = settings['hooks'] ||= {}
          (hooks['SessionStart'] ||= []) << { 'matcher' => MATCHER,
                                              'hooks' => [{ 'type' => 'command', 'command' => command }] }
        end

        private

        def groups(settings) = settings.dig('hooks', 'SessionStart') || []
        def group_hooks(group) = group.is_a?(Hash) && group['hooks'].is_a?(Array) ? group['hooks'] : []

        def prune_group(group, owned)
          hooks = group_hooks(group).reject(&owned)
          return group if hooks.size == group_hooks(group).size

          group.merge('hooks' => hooks) unless hooks.empty?
        end

        def replace_groups(settings, kept)
          hooks = settings['hooks']
          kept.empty? ? hooks.delete('SessionStart') : hooks['SessionStart'] = kept
          settings.delete('hooks') if hooks.empty?
        end
      end

      # Antigravity stores named hook groups at top level in ~/.gemini/config/hooks.json.
      class Antigravity
        GROUP = 'shaka-update-check'

        def path = '.gemini/config/hooks.json'
        def label = 'Antigravity'
        def subject = 'Antigravity hooks'
        def shape_error = 'do not hold a JSON object with a valid hooks map'

        def valid?(settings)
          return false unless settings.is_a?(Hash)

          group = settings[GROUP]
          group.nil? || (group.is_a?(Hash) && (group['SessionStart'].nil? || group['SessionStart'].is_a?(Array)))
        end

        def owned_commands(settings, owned)
          entries(settings).select(&owned).map { it['command'] }
        end

        def installed?(settings, owned, command) = owned_commands(settings, owned) == [command]

        def remove_owned(settings, owned)
          return if owned_commands(settings, owned).empty?

          kept = entries(settings).reject(&owned)
          group = settings[GROUP]
          kept.empty? ? group.delete('SessionStart') : group['SessionStart'] = kept
          settings.delete(GROUP) if group.empty?
        end

        def add(settings, command)
          group = settings[GROUP] ||= {}
          (group['SessionStart'] ||= []) << { 'type' => 'command', 'command' => command }
        end

        private

        def entries(settings) = settings.dig(GROUP, 'SessionStart') || []
      end

      FORMATS = { 'claude' => Claude.new.freeze, 'antigravity' => Antigravity.new.freeze }.freeze

      def self.for(agent)
        FORMATS.fetch(agent) { raise ArgumentError, "Unsupported session hook agent: #{agent}" }
      end
    end
  end
end
