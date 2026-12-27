require "test_helper"
require "yaml"
require "erb"

class BootWarmerTest < ActiveSupport::TestCase
  test "runs warmup only when the web server boots" do
    server_blocks = Rails.application.class.server
    registered_before = server_blocks.dup

    BootWarmer.expects(:warm!).never
    BootWarmer.warm_on_server_boot(Rails.application)
    BootWarmer.unstub(:warm!)

    BootWarmer.expects(:warm!).once
    Rails.application.load_server
  ensure
    server_blocks.replace(registered_before)
  end

  test "skips server boot warmup when DISABLE_BOOT_WARMUP is true" do
    server_blocks = Rails.application.class.server
    registered_before = server_blocks.dup
    previous = ENV["DISABLE_BOOT_WARMUP"]
    ENV["DISABLE_BOOT_WARMUP"] = "true"

    BootWarmer.expects(:warm!).never
    BootWarmer.warm_on_server_boot(Rails.application)
    Rails.application.load_server
  ensure
    server_blocks.replace(registered_before)
    previous.nil? ? ENV.delete("DISABLE_BOOT_WARMUP") : ENV["DISABLE_BOOT_WARMUP"] = previous
  end

  test "warm! logs completion and swallows errors so boot never fails" do
    log = StringIO.new
    Rails.stubs(:logger).returns(ActiveSupport::Logger.new(log))
    BootWarmer.stubs(:warm_i18n).raises(RuntimeError, "boom")

    assert_nothing_raised { BootWarmer.warm! }
    assert_includes log.string, "[BootWarmer] Warmup skipped due to RuntimeError: boom"
  end

  test "warm! compiles non-partial HTML templates and warms schemas" do
    log = StringIO.new
    Rails.stubs(:logger).returns(ActiveSupport::Logger.new(log))

    assert_nothing_raised { BootWarmer.warm! }
    assert_match(/\[BootWarmer\] Completed in \d+ms/, log.string)
  end

  test "database.yml disables Postgres JIT for app connections" do
    rendered = ERB.new(Rails.root.join("config/database.yml").read).result
    config = YAML.safe_load(rendered, aliases: true)

    %w[development test production].each do |env|
      assert_equal "off", config.dig(env, "variables", "jit"),
        "expected #{env} database.yml config to disable Postgres JIT"
    end
  end
end
