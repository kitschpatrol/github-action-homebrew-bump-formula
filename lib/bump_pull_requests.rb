# frozen_string_literal: true

# Keeps at most one open `brew bump-formula-pr` pull request per formula: a
# version that already has an open pull request is skipped, and once a newer
# version's pull request is open, the older ones are closed.
module BumpPullRequests
  module_function

  # The branch `brew bump-formula-pr` pushes, mirroring `branch_name` in
  # Homebrew's `dev-cmd/bump-formula-pr.rb`.
  #
  # @param name [String] formula name, e.g. `test-formula-url`
  # @param version [#to_s] new version, e.g. `0.1.12`
  # @return [String] e.g. `bump-test-formula-url-0.1.12`
  def branch_name(name, version)
    "bump-#{name}-#{version}"
  end

  # Selects a formula's bump pull requests. `brew bump-formula-pr` titles them
  # `<name> <version>`, so checking the title as well as the branch keeps
  # `test-formula` from matching `test-formula-url`.
  #
  # @param pull_requests [Array<Hash>] GitHub REST pull request objects
  # @param name [String] formula name
  # @return [Array<Hash>]
  def for_formula(pull_requests, name)
    pull_requests.select do |pull_request|
      pull_request.dig("head", "ref").to_s.start_with?("bump-#{name}-") &&
        pull_request["title"].to_s.start_with?("#{name} ")
    end
  end

  # Bumps a formula unless an open pull request already proposes the version.
  # Once the new pull request is open, closes the formula's other bump pull
  # requests from the same author. If the bump fails, they stay open.
  #
  # @param github [#open_pull_requests, #close_superseded] GitHub API access
  # @param repo [String] the tap's repository, e.g. `Homebrew/homebrew-core`
  # @param name [String] formula name
  # @param version [#to_s] new version
  # @param force [Boolean] bump even if an open pull request already proposes the version
  # @yield runs `brew bump-formula-pr`
  # @return [void]
  def bump(github:, repo:, name:, version:, force:)
    branch = branch_name(name, version)
    previous = for_formula(github.open_pull_requests(repo), name)

    existing = previous.find { |pull_request| pull_request.dig("head", "ref") == branch }
    if existing && !force
      puts "Skipping #{name} #{version}, pull request already open: #{existing["html_url"]}"
      return
    end

    yield
    return if previous.empty?

    replacement =
      for_formula(github.open_pull_requests(repo), name).find do |pull_request|
        pull_request.dig("head", "ref") == branch
      end
    if replacement.nil?
      warn "Could not find the new pull request on #{branch}, so leaving older ones open: #{urls(previous)}"
      return
    end

    author = replacement.dig("user", "login")
    previous
      .select { |pull_request| pull_request["number"] != replacement["number"] }
      .select { |pull_request| pull_request.dig("user", "login") == author }
      .each { |pull_request| github.close_superseded(repo, pull_request, replacement) }
  end

  # @param pull_requests [Array<Hash>]
  # @return [String] the pull requests' URLs, space-separated
  def urls(pull_requests)
    pull_requests.map { |pull_request| pull_request["html_url"] }.join(" ")
  end
end
