require "test_helper"

class Recipes::CoverImageTest < ActiveSupport::TestCase
  IMAGE_URL = "https://example.com/cover.png"

  setup do
    @recipe = recipes(:one)
  end

  test "attaches a public image" do
    stub_image(body: file_fixture("test_image.png").binread, content_type: "image/png")

    outcome = Recipes::CoverImage.attach_from_url(@recipe, IMAGE_URL)

    assert_equal Recipes::CoverImage::Outcome.new(status: :attached, reason: nil), outcome
    assert_equal "image/png", @recipe.reload.cover_image.content_type
    assert_equal "cover.png", @recipe.cover_image.filename.to_s
  end

  test "keeps only the final body across a redirect" do
    stub_request(:get, "https://example.com/old.png")
      .to_return(status: 301, body: "<html>Moved</html>", headers: { "Location" => IMAGE_URL })
    stub_image(body: file_fixture("test_image.png").binread, content_type: "image/png")

    assert_equal :attached, Recipes::CoverImage.attach_from_url(@recipe, "https://example.com/old.png").status
    assert_equal file_fixture("test_image.png").binread, @recipe.reload.cover_image.download
  end

  test "blocks a redirect to a private address" do
    stub_request(:get, IMAGE_URL).to_return(status: 302, headers: { "Location" => "http://10.0.0.1/cover.png" })
    internal = stub_request(:get, "http://10.0.0.1/cover.png")

    assert_skipped :unsafe_url
    assert_not_requested internal
  end

  test "aborts a body over 15 MB" do
    stub_image(body: "\x89PNG".b + ("x" * 15.megabytes), content_type: "image/png")

    assert_skipped :too_large
  end

  test "refuses SVG" do
    stub_image(body: %(<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>), content_type: "image/svg+xml")

    assert_skipped :not_an_image
  end

  test "refuses HTML served as an image" do
    stub_image(body: "<!DOCTYPE html><html><body>Not found</body></html>", content_type: "image/jpeg")

    assert_skipped :not_an_image
  end

  test "skips an empty body" do
    stub_image(body: "", content_type: "image/png")

    assert_skipped :empty
  end

  test "reports a server that stops sending" do
    stub_request(:get, IMAGE_URL).to_raise(Net::ReadTimeout)

    assert_skipped :timeout
  end

  test "requires https when asked" do
    outcome = Recipes::CoverImage.attach_from_url(@recipe, "http://example.com/cover.png", require_https: true)

    assert_equal Recipes::CoverImage::Outcome.new(status: :skipped, reason: :not_https), outcome
  end

  private

  def stub_image(body:, content_type:)
    stub_request(:get, IMAGE_URL).to_return(status: 200, body:, headers: { "Content-Type" => content_type })
  end

  def assert_skipped(reason)
    assert_equal Recipes::CoverImage::Outcome.new(status: :skipped, reason:), Recipes::CoverImage.attach_from_url(@recipe, IMAGE_URL)
    assert_not @recipe.reload.cover_image.attached?
  end
end
