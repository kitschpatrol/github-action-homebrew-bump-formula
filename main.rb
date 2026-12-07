# frozen_string_literal: true

require 'formula'
require 'system_command'
require 'utils/github'
require_relative 'lib/bump_pull_requests'

class Object
  def false?
    nil?
  end
end

class String
  def false?
    empty? || strip == 'false'
  end
end

module Homebrew
  extend Utils::Output::Mixin
  extend SystemCommand::Helpers
  module_function

  def print_command(*cmd)
    puts "[command]#{cmd.join(' ').gsub("\n", ' ')}"
  end

  def brew(*args)
    print_command ENV["HOMEBREW_BREW_FILE"], *args
    SystemCommand.safe_system ENV["HOMEBREW_BREW_FILE"], *args
  end

  def git(*args)
    print_command ENV["HOMEBREW_GIT"], *args
    SystemCommand.safe_system ENV["HOMEBREW_GIT"], *args
  end

  def read_brew(*args)
    print_command ENV["HOMEBREW_BREW_FILE"], *args
    output = `#{ENV["HOMEBREW_BREW_FILE"]} #{args.join(' ')}`.chomp
    odie output if $CHILD_STATUS.exitstatus != 0
    output
  end

  # Lists a repository's open pull requests, for BumpPullRequests.
  #
  # @param repo [String] e.g. `kitschpatrol/homebrew-tap`
  # @return [Array<Hash>] GitHub REST pull request objects
  def open_pull_requests(repo)
    pull_requests = []
    GitHub::API.paginate_rest("#{GitHub::API_URL}/repos/#{repo}/pulls", additional_query_params: 'state=open') do |page|
      pull_requests.concat(page)
    end
    pull_requests
  end

  # Closes a bump pull request that a newer one supersedes, then deletes its
  # branch, for BumpPullRequests. Failures only warn, since the newer pull
  # request is already open.
  #
  # @param repo [String] repository the pull request is in
  # @param pull_request [Hash] GitHub REST pull request object to close
  # @param replacement [Hash] GitHub REST pull request object that supersedes it
  # @return [void]
  def close_superseded(repo, pull_request, replacement)
    GitHub.create_issue_comment(repo, pull_request['number'], "Superseded by ##{replacement['number']}.")
    GitHub::API.open_rest("#{GitHub::API_URL}/repos/#{repo}/pulls/#{pull_request['number']}",
                          data: { state: 'closed' }, request_method: :PATCH)
    puts "Closed superseded pull request #{pull_request['html_url']}"
    delete_branch(pull_request)
  rescue GitHub::API::Error => e
    opoo "Could not close superseded pull request #{pull_request['html_url']}: #{e.message}"
  end

  # Deletes a pull request's head branch. Failures only warn.
  #
  # @param pull_request [Hash] GitHub REST pull request object
  # @return [void]
  def delete_branch(pull_request)
    head_repo = pull_request.dig('head', 'repo', 'full_name')
    branch = pull_request.dig('head', 'ref')
    return if head_repo.nil? # The fork it came from was deleted

    # `open_rest` only sends `request_method` along with a request body, so send an empty one
    GitHub::API.open_rest("#{GitHub::API_URL}/repos/#{head_repo}/git/refs/heads/#{branch}",
                          data: {}, request_method: :DELETE)
    puts "Deleted branch #{head_repo}:#{branch}"
  rescue GitHub::API::Error => e
    opoo "Could not delete branch #{head_repo}:#{branch}: #{e.message}"
  end

  # Get inputs
  message = ENV['HOMEBREW_BUMP_MESSAGE']
  user_name = ENV['HOMEBREW_GIT_NAME']
  user_email = ENV['HOMEBREW_GIT_EMAIL']
  org = ENV['HOMEBREW_BUMP_ORG']
  no_fork = ENV['HOMEBREW_BUMP_NO_FORK']
  tap = ENV['HOMEBREW_BUMP_TAP']
  tap_url = ENV['HOMEBREW_BUMP_TAP_URL']
  branch = ENV['HOMEBREW_BUMP_BRANCH']
  formula = ENV['HOMEBREW_BUMP_FORMULA']
  tag = ENV['HOMEBREW_BUMP_TAG']
  revision = ENV['HOMEBREW_BUMP_REVISION']
  force = ENV['HOMEBREW_BUMP_FORCE']
  livecheck = ENV['HOMEBREW_BUMP_LIVECHECK']

  # Check inputs
  if livecheck.false?
    odie "Need 'formula' input specified" if formula.blank?
    odie "Need 'tag' input specified" if tag.blank?
  end

  # Avoid using the GitHub API whenever possible.
  # This helps users who use application tokens instead of personal access tokens.
  # Application tokens don't work with GitHub API's `/user` endpoit.
  if user_name.blank? && user_email.blank?
    # Get user details
    user = GitHub::API.open_rest "#{GitHub::API_URL}/user"
    user_id = user['id']
    user_login = user['login']
    user_name = user['name'] || user['login'] if user_name.blank?
    user_email = user['email'] || (
      # https://help.github.com/en/github/setting-up-and-managing-your-github-user-account/setting-your-commit-email-address
      user_created_at = Date.parse user['created_at']
      plus_after_date = Date.parse '2017-07-18'
      need_plus_email = (user_created_at - plus_after_date).positive?
      user_email = "#{user_login}@users.noreply.github.com"
      user_email = "#{user_id}+#{user_email}" if need_plus_email
      user_email
    ) if user_email.blank?
  end

  # Tell git who you are
  git 'config', '--global', 'user.name', user_name
  git 'config', '--global', 'user.email', user_email

  if tap.blank?
    brew 'tap', 'homebrew/core', '--force'
  else
    # Tap the requested tap if applicable
    brew 'tap', tap, *(tap_url unless tap_url.blank?)
    brew 'trust', tap
  end

  # `brew bump-formula-pr` branches from and targets the tap clone's
  # origin/HEAD, so repoint it to bump against a non-default branch.
  unless branch.blank?
    tap_path = Tap.fetch(tap.blank? ? 'homebrew/core' : tap).path
    git '-C', tap_path, 'fetch', 'origin', "#{branch}:refs/remotes/origin/#{branch}"
    git '-C', tap_path, 'remote', 'set-head', 'origin', branch
  end

  # Append additional PR message
  message = if message.blank?
              ''
            else
              message + "\n\n"
            end
  message += '[`github-action-homebrew-bump-formula`](https://github.com/kitschpatrol/github-action-homebrew-bump-formula)'

  brew_repo = read_brew '--repository'

  # Bypass the PyPI release cooldown for the bumped formula's own package,
  # otherwise bumping right after a release fails to resolve resources.
  # Dependencies still respect the cooldown and official taps are unaffected.
  # This is what `brew update-python-resources --ignore-main-package-cooldown`
  # does, but `brew bump-formula-pr` doesn't expose it.
  git '-C', brew_repo, 'apply', "#{__dir__}/bump-formula-pr-cooldown.rb.patch"

  git '-C', brew_repo, 'apply', "#{__dir__}/bump-formula-pr.rb.patch" unless force.false?

  # Work out which formulae to bump, to which version, and with which arguments
  bumps = []
  if livecheck.false?
    # Change formula name to full name
    formula = tap + '/' + formula unless tap.blank?

    # Get info about formula
    loaded_formula = Formula[formula]
    is_git = loaded_formula.stable.downloader.is_a? GitDownloadStrategy

    # Prepare tag and url
    tag = tag.delete_prefix 'refs/tags/'
    version = Version.parse tag

    version_args = is_git ? ["--tag=#{tag}", "--revision=#{revision}"] : ["--version=#{version}"]
    bumps << [loaded_formula, version.to_s, version_args]
  else
    # Support multiple formulae in input and change to full names if tap
    unless formula.blank?
      formula = formula.split(/[ ,\n]/).reject(&:blank?)
      formula = formula.map { |f| tap + '/' + f } unless tap.blank?
    end

    # Get livecheck info. When checking a whole tap with no explicit formulae,
    # `brew livecheck` exits non-zero if the tap has none; treat that as a
    # no-op so taps that are empty or currently casks-only don't fail.
    json = if !tap.blank? && formula.blank? && Tap.fetch(tap).formula_files.empty?
             opoo "Tap '#{tap}' has no formulae; nothing to bump."
             '[]'
           else
             read_brew 'livecheck',
                       '--formula',
                       '--quiet',
                       '--newer-only',
                       '--full-name',
                       '--json',
                       *("--tap=#{tap}" if !tap.blank? && formula.blank?),
                       *(formula unless formula.blank?)
           end

    JSON.parse(json).each do |info|
      next unless info['version'] # livecheck couldn't check this formula

      version = info['version']['latest']
      bumps << [Formulary.factory(info['formula']), version, ["--version=#{version}"]]
    end
  end

  # Bump each formula, carrying on past failures so one broken formula doesn't block the rest
  failed = []
  bumps.each do |loaded_formula, version, version_args|
    puts "Processing formula: #{loaded_formula.full_name}, version: #{version}"

    BumpPullRequests.bump(github: self, repo: loaded_formula.tap.remote_repository, name: loaded_formula.name,
                          version:, force: !force.false?) do
      brew 'bump-formula-pr',
           '--no-audit',
           '--no-browse',
           "--message=#{message}",
           *version_args,
           *("--fork-org=#{org}" unless org.blank?),
           *("--no-fork" unless no_fork.false?),
           *("--force" unless force.false?),
           loaded_formula.full_name
    end
  rescue ErrorDuringExecution, GitHub::API::Error => e
    puts "Error bumping #{loaded_formula.full_name}: #{e.message}"
    failed << loaded_formula.full_name
  end

  odie "Could not bump #{failed.join(', ')}, see the errors above" unless failed.empty?
end
