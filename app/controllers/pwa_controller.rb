class PwaController < ApplicationController
  skip_authentication
  skip_forgery_protection

  def manifest
    # Force JSON format to avoid MissingTemplate errors when browsers request /manifest
    # with HTML Accept headers (Safari Mobile does this for PWA manifest discovery)
    render "pwa/manifest", formats: [ :json ], content_type: "application/manifest+json"
  end

  def service_worker
    # Explicitly render JS template to avoid format negotiation issues
    source = render_to_string("pwa/service-worker", formats: [ :js ], layout: false)
    # Keep push/offline handlers active in tests without letting pages-v1 serve
    # stale HTML across tests that mutate the database directly.
    source = "self.__DISABLE_SWR_PAGES__ = true;\n#{source}" if Rails.env.test?
    render plain: source, content_type: "application/javascript"
  end
  # Renders app/views/pwa/service-worker.js with content type application/javascript
end
