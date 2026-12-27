# frozen_string_literal: true

# Pre-warms I18n locales, ActiveRecord table schemas/attribute methods,
# non-partial HTML templates, and the Propshaft asset index during web server
# boot so the first user request after a deploy does not pay the cold-compile
# and post-boot GC cliff.
module BootWarmer
  module_function

  # Registered as a server block (run from Rails.application.load_server in
  # config.ru) so warmup runs once when Puma boots, never for rake tasks,
  # migrations, console, runner, or Sidekiq workers.
  def warm_on_server_boot(app)
    app.server do
      next if ENV["DISABLE_BOOT_WARMUP"] == "true"

      warm!
    end
  end

  def warm!
    started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    warm_i18n
    warm_active_record
    warm_views
    warm_assets
    GC.start

    elapsed_ms = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at) * 1000).round
    Rails.logger.info("[BootWarmer] Completed in #{elapsed_ms}ms")
  rescue StandardError => e
    Rails.logger.warn("[BootWarmer] Warmup skipped due to #{e.class}: #{e.message}")
  end

  def warm_i18n
    I18n.backend.eager_load! if I18n.backend.respond_to?(:eager_load!)
  end

  def warm_active_record
    ActiveRecord::Base.connection_pool.with_connection do |connection|
      ApplicationRecord.descendants.each do |model|
        next if model.abstract_class? || model.table_name.blank?
        next unless connection.data_source_exists?(model.table_name)

        model.define_attribute_methods
      end
    end
  end

  def warm_views
    views_root = Rails.root.join("app/views")
    return unless views_root.directory?

    lookup_context = ActionView::LookupContext.new(ApplicationController.view_paths, formats: [ :html ])
    view = ApplicationController.view_context_class.new(lookup_context, {}, ApplicationController.new)

    Dir.glob(views_root.join("**/*.html.erb")).each do |file|
      basename = File.basename(file)
      next if basename.start_with?("_")

      relative = Pathname.new(file).relative_path_from(views_root).to_s.delete_suffix(".html.erb")
      prefix, name = relative.include?("/") ? [ File.dirname(relative), File.basename(relative) ] : [ "", relative ]
      template = lookup_context.find_template(name, [ prefix ], false)
      template.send(:compile!, view)
    rescue ActionView::MissingTemplate, ActionView::Template::Error
      next
    end
  end

  def warm_assets
    assets = Rails.application.assets
    assets.load_path.assets if assets.respond_to?(:load_path) && assets.load_path.respond_to?(:assets)
  end
end
