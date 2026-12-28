require "test_helper"

class SwrPageCacheTest < ActiveSupport::TestCase
  class Harness
    include SwrPageCache
    public :sanitize_swr_html, :restore_swr_html, :merge_vary_header
  end

  test "replaces and restores per-request CSRF token and CSP nonce" do
    harness = Harness.new
    html = %(<meta name="csrf-token" content="tok-123"><script nonce="non-456">ok()</script>)

    sanitized = harness.sanitize_swr_html(html, csrf_token: "tok-123", csp_nonce: "non-456")
    assert_not_includes sanitized, "tok-123"
    assert_not_includes sanitized, "non-456"
    assert_includes sanitized, SwrPageCache::CSRF_PLACEHOLDER
    assert_includes sanitized, SwrPageCache::CSP_NONCE_PLACEHOLDER

    restored = harness.restore_swr_html(sanitized, csrf_token: "tok-new", csp_nonce: "non-new")
    assert_includes restored, %(content="tok-new")
    assert_includes restored, %(nonce="non-new")
    assert_not_includes restored, SwrPageCache::CSRF_PLACEHOLDER
    assert_not_includes restored, SwrPageCache::CSP_NONCE_PLACEHOLDER
  end

  test "merges Vary headers case-insensitively without duplicates" do
    harness = Harness.new
    merged = harness.merge_vary_header("accept, Origin", "Accept, X-SWR-Revalidate")
    assert_equal "accept, Origin, X-SWR-Revalidate", merged
  end
end
