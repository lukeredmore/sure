# Shared HTTP ETag / conditional-GET and safe full-page HTML caching helpers
# for hot authenticated routes (dashboard, reports, account show).
#
# Full-page HTML is stored in PageCache (encrypted per family, compressed, and
# LRU-bounded) with per-request CSRF tokens and CSP nonces replaced by
# placeholders so one session's tokens are never served to another.
module SwrPageCache
  extend ActiveSupport::Concern

  CSRF_PLACEHOLDER = "__SWR_CSRF_TOKEN__".freeze
  CSP_NONCE_PLACEHOLDER = "__SWR_CSP_NONCE__".freeze

  private
    # Sets `Cache-Control: private, no-cache` so browsers and the service worker
    # always revalidate with the server's ETag instead of serving an unvalidated
    # HTTP cache hit. Returns true if the response is fresh (304 sent).
    #
    # Includes CSRF protection state so a toggled or rotated token never gets a
    # 304 pointing at a stale `<meta name="csrf-token">`.
    def swr_fresh?(etag:, last_modified: nil)
      return false unless perform_caching && request.get? && request.format.html? && flash.empty?

      response.headers["Cache-Control"] = "private, no-cache"
      response.headers["Vary"] = merge_vary_header(response.headers["Vary"], "Accept, X-SWR-Revalidate")
      csrf_state = protect_against_forgery? ? Digest::SHA256.hexdigest(session[:_csrf_token].to_s) : "no-csrf"
      fresh_when(etag: [ etag, csrf_state ], last_modified: last_modified, public: false)
      performed?
    end

    def merge_vary_header(existing, additions)
      parts = existing.to_s.split(",").map(&:strip).reject(&:empty?)
      additions.split(",").map(&:strip).each do |part|
        parts << part unless parts.any? { |p| p.casecmp?(part) }
      end
      parts.join(", ")
    end

    def sanitize_swr_html(html, csrf_token:, csp_nonce:)
      sanitized = html.dup
      sanitized.gsub!(csrf_token, CSRF_PLACEHOLDER) if csrf_token.present?
      sanitized.gsub!(csp_nonce, CSP_NONCE_PLACEHOLDER) if csp_nonce.present?
      sanitized
    end

    def restore_swr_html(html, csrf_token:, csp_nonce:)
      restored = html.dup
      restored.gsub!(CSRF_PLACEHOLDER, csrf_token.to_s)
      restored.gsub!(CSP_NONCE_PLACEHOLDER, csp_nonce.to_s)
      restored
    end
end
