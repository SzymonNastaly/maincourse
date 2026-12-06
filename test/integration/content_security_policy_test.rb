require "test_helper"

class ContentSecurityPolicyTest < ActionDispatch::IntegrationTest
  test "sign-in page serves a strict nonce-based CSP matching importmap script tags" do
    get new_session_path
    assert_response :success

    first_nonce = assert_valid_csp_response(expect_importmap: true)

    get new_session_path
    assert_response :success

    second_nonce = assert_valid_csp_response(expect_importmap: true)
    assert_not_equal first_nonce, second_nonce, "CSP nonce must rotate on every request"
  end

  test "authenticated recipes page serves a valid CSP matching importmap script tags" do
    sign_in_as users(:one)

    get recipes_path
    assert_response :success

    first_nonce = assert_valid_csp_response(expect_importmap: true)

    get recipes_path
    assert_response :success

    second_nonce = assert_valid_csp_response(expect_importmap: true)
    assert_not_equal first_nonce, second_nonce
  end

  test "avo admin serves a valid CSP with nonces matching all rendered script tags" do
    admin = users(:one)
    admin.update!(admin: true)
    sign_in_as admin

    get "/avo"
    follow_redirect! while response.redirect?
    assert_response :success

    nonce = assert_valid_csp_response(expect_importmap: false)

    scripts = css_select("script")
    assert_not_empty scripts, "Expected Avo page to render script tags"
    scripts.each do |script|
      assert_equal nonce, script["nonce"], "Expected Avo script tag to match CSP nonce: #{script.to_html}"
    end
  end

  private
    def assert_valid_csp_response(expect_importmap:)
      assert_nil response.headers["Content-Security-Policy-Report-Only"]

      header = response.headers["Content-Security-Policy"]
      assert_predicate header, :present?, "Expected Content-Security-Policy header"

      directives = parse_csp(header)
      assert_equal "'self'", directives["default-src"]
      assert_equal "'self'", directives["base-uri"]
      assert_equal "'none'", directives["object-src"]
      assert_equal "'none'", directives["frame-ancestors"]
      assert_equal "'self' 'unsafe-inline'", directives["style-src"]
      assert_includes directives["img-src"].split, "https:"
      assert_includes directives["img-src"].split, "data:"
      assert_includes directives["img-src"].split, "blob:"
      assert_includes directives["font-src"].split, "https:"
      assert_includes directives["font-src"].split, "data:"
      assert_includes directives["connect-src"].split, "'self'"
      assert_includes directives["connect-src"].split, "wss:"
      assert_includes directives["form-action"].split, "'self'"
      assert_includes directives["form-action"].split, "https://appleid.apple.com"
      assert_includes directives["form-action"].split, "https://accounts.google.com"

      script_sources = directives.fetch("script-src").split
      assert_includes script_sources, "'self'"
      nonce_source = script_sources.find { |source| source.start_with?("'nonce-") && source.end_with?("'") }
      assert_predicate nonce_source, :present?, "Expected script-src to include a nonce"

      nonce = nonce_source.delete_prefix("'nonce-").delete_suffix("'")
      assert_operator nonce.length, :>=, 16

      assert_select "meta[name='csp-nonce'][content='#{nonce}']", count: 1

      if expect_importmap
        importmap_tag = css_select("script[type='importmap']").sole
        assert_equal nonce, importmap_tag["nonce"]

        module_tag = css_select("script[type='module']").sole
        assert_equal nonce, module_tag["nonce"]
      end

      nonce
    end

    def parse_csp(header)
      header.split(";").each_with_object({}) do |directive, map|
        name, value = directive.strip.split(/\s+/, 2)
        map[name] = value if name.present?
      end
    end
end
