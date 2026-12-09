# frozen_string_literal: true

RSpec.configure do |config|
  # Chain clauses make custom matchers like `have_pane(...).on_the(:top)` say
  # themselves in failure messages.
  config.expect_with :rspec do |expectations|
    expectations.include_chain_clauses_in_custom_matcher_descriptions = true
  end

  config.mock_with :rspec do |mocks|
    mocks.verify_partial_doubles = true
  end

  config.filter_run_when_matching :focus
  config.disable_monkey_patching!
  config.example_status_persistence_file_path = "spec/examples.txt"
  config.default_formatter = "doc" if config.files_to_run.one?

  # The specs share one tmux server; a random order shows up anything they leak
  # between each other.
  config.order = :random
  Kernel.srand config.seed
end
