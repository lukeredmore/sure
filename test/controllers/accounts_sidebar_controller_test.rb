require "test_helper"

class AccountsSidebarControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
  end

  test "sidebar renders the desktop turbo frame without layout" do
    get sidebar_accounts_path

    assert_response :ok
    assert_select "turbo-frame#desktop-account-sidebar[target='_top']" do
      assert_select "#account-sidebar-tabs"
    end
    refute_includes response.body, "<html"
  end

  test "sidebar renders the mobile turbo frame when mobile=true" do
    get sidebar_accounts_path(mobile: true)

    assert_response :ok
    assert_select "turbo-frame#mobile-account-sidebar[target='_top']" do
      assert_select "#account-sidebar-tabs"
    end
  end

  test "layout keeps desktop sidebar permanent, lazy-loads mobile sidebar, and includes draw-first skeleton" do
    get root_path

    assert_response :ok
    assert_select "[id^='account-sidebar-'][data-turbo-permanent] #account-sidebar-tabs", count: 1
    assert_select "[id^='mobile-account-sidebar-'][data-turbo-permanent] turbo-frame#mobile-account-sidebar[loading='lazy'][src='#{sidebar_accounts_path(mobile: true)}']", count: 1
    assert_select "[data-app-layout-target='navSkeleton']"
    assert_select "[data-app-layout-target='pageContent']"
  end
end
