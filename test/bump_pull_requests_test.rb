# frozen_string_literal: true

# Run with `brew ruby test/bump_pull_requests_test.rb`

require "minitest/autorun"
require_relative "../lib/bump_pull_requests"

REPO = "kitschpatrol/homebrew-tap"

def pull_request(number, title, branch, author: "kitschpatrol")
  {
    "number" => number,
    "title" => title,
    "html_url" => "https://github.com/#{REPO}/pull/#{number}",
    "head" => {
      "ref" => branch,
      "repo" => {
        "full_name" => "#{author}/homebrew-tap",
      },
    },
    "user" => {
      "login" => author,
    },
  }
end

# Stands in for the GitHub API: returns each listing in turn and records closes.
class FakeGitHub
  attr_reader :closed

  def initialize(*listings)
    @listings = listings
    @closed = []
  end

  def open_pull_requests(repo)
    raise ArgumentError, "unexpected repo #{repo}" unless repo == REPO
    raise "listed open pull requests more often than expected" if @listings.empty?

    @listings.shift
  end

  def close_superseded(_repo, pull_request, replacement)
    @closed << [pull_request["number"], replacement["number"]]
  end

  def listings_left
    @listings.length
  end
end

class BranchNameTest < Minitest::Test
  def test_matches_bump_formula_pr
    assert_equal "bump-test-formula-url-0.1.12",
                 BumpPullRequests.branch_name("test-formula-url", "0.1.12")
  end
end

class ForFormulaTest < Minitest::Test
  def test_selects_only_the_formulas_bump_pull_requests
    url = pull_request(10, "test-formula-url 0.1.11", "bump-test-formula-url-0.1.11")
    others = [
      pull_request(20, "test-formula-url-extra 1.0.0", "bump-test-formula-url-extra-1.0.0"),
      pull_request(21, "Update dependencies.", "update-dependencies"),
      pull_request(22, "test-formula-url: fix caveats", "bump-test-formula-url-caveats"),
    ]

    assert_equal [url], BumpPullRequests.for_formula([*others, url], "test-formula-url")
  end

  def test_shorter_name_does_not_match_longer_one
    url = pull_request(10, "test-formula-url 0.1.11", "bump-test-formula-url-0.1.11")

    assert_empty BumpPullRequests.for_formula([url], "test-formula")
  end

  def test_no_pull_requests
    assert_empty BumpPullRequests.for_formula([], "test-formula-url")
  end
end

class BumpTest < Minitest::Test
  def bump(github, version, force: false, &block)
    BumpPullRequests.bump(
      github:,
      repo: REPO,
      name: "test-formula-url",
      version:,
      force:,
      &(block || proc {})
    )
  end

  def test_skips_when_version_already_has_an_open_pull_request
    github =
      FakeGitHub.new([pull_request(12, "test-formula-url 0.1.12", "bump-test-formula-url-0.1.12")])
    bumped = false

    assert_output(%r{Skipping test-formula-url 0\.1\.12.*pull/12}) do
      bump(github, "0.1.12") { bumped = true }
    end
    refute bumped
    assert_empty github.closed
  end

  def test_force_bumps_even_when_version_already_has_an_open_pull_request
    existing = pull_request(12, "test-formula-url 0.1.12", "bump-test-formula-url-0.1.12")
    older = pull_request(11, "test-formula-url 0.1.11", "bump-test-formula-url-0.1.11")
    github = FakeGitHub.new([older, existing], [older, existing])
    bumped = false

    bump(github, "0.1.12", force: true) { bumped = true }

    assert bumped
    assert_equal [[11, 12]], github.closed
  end

  def test_bumps_when_no_pull_request_is_open
    github = FakeGitHub.new([])
    bumped = false

    bump(github, "0.1.12") { bumped = true }

    assert bumped
    assert_empty github.closed
    assert_equal 0, github.listings_left
  end

  def test_closes_older_pull_requests_once_the_new_one_is_open
    older = [
      pull_request(10, "test-formula-url 0.1.10", "bump-test-formula-url-0.1.10"),
      pull_request(11, "test-formula-url 0.1.11", "bump-test-formula-url-0.1.11"),
    ]
    replacement = pull_request(12, "test-formula-url 0.1.12", "bump-test-formula-url-0.1.12")
    github = FakeGitHub.new(older, [*older, replacement])

    bump(github, "0.1.12")

    assert_equal [[10, 12], [11, 12]], github.closed
  end

  def test_leaves_other_authors_pull_requests_open
    mine = pull_request(10, "test-formula-url 0.1.10", "bump-test-formula-url-0.1.10")
    theirs =
      pull_request(
        30,
        "test-formula-url 0.1.11",
        "bump-test-formula-url-0.1.11",
        author: "someone-else",
      )
    replacement = pull_request(12, "test-formula-url 0.1.12", "bump-test-formula-url-0.1.12")
    github = FakeGitHub.new([mine, theirs], [mine, theirs, replacement])

    bump(github, "0.1.12")

    assert_equal [[10, 12]], github.closed
  end

  def test_leaves_other_formulas_pull_requests_open
    other_formula =
      pull_request(20, "test-formula-url-extra 1.0.0", "bump-test-formula-url-extra-1.0.0")
    older = pull_request(10, "test-formula-url 0.1.10", "bump-test-formula-url-0.1.10")
    replacement = pull_request(12, "test-formula-url 0.1.12", "bump-test-formula-url-0.1.12")
    github = FakeGitHub.new([other_formula, older], [other_formula, older, replacement])

    bump(github, "0.1.12")

    assert_equal [[10, 12]], github.closed
  end

  def test_failed_bump_leaves_older_pull_requests_open
    github =
      FakeGitHub.new([pull_request(10, "test-formula-url 0.1.10", "bump-test-formula-url-0.1.10")])

    assert_raises(RuntimeError) { bump(github, "0.1.12") { raise "Download failed" } }
    assert_empty github.closed
  end

  def test_leaves_older_pull_requests_open_when_new_one_is_not_found
    older = [pull_request(10, "test-formula-url 0.1.10", "bump-test-formula-url-0.1.10")]
    github = FakeGitHub.new(older, older)

    assert_output(
      nil,
      %r{Could not find the new pull request on bump-test-formula-url-0\.1\.12.*pull/10},
    ) { bump(github, "0.1.12") }
    assert_empty github.closed
  end
end
