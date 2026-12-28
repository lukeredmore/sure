require "test_helper"

class AccountLogoBackfillJobTest < ActiveJob::TestCase
  test "queues a fetch for visible accounts with a domain and no logo" do
    Account.update_all(institution_domain: nil)
    without_logo = accounts(:depository)
    without_logo.update_columns(institution_domain: "tbank.ru")
    with_logo = accounts(:credit_card)
    with_logo.update_columns(institution_domain: "sberbank.ru")
    with_logo.logo.attach(io: file_fixture("square-placeholder.png").open, filename: "mine.png")

    AccountLogoBackfillJob.perform_now

    assert_enqueued_jobs 1, only: AccountLogoFetchJob
    assert_enqueued_with(job: AccountLogoFetchJob, args: [ without_logo ])
  end

  test "queues a bounded batch per run and continues from where it stopped" do
    Account.update_all(institution_domain: nil)
    first, second = [ accounts(:depository), accounts(:credit_card) ].sort_by(&:id)
    [ first, second ].each { |account| account.update_columns(institution_domain: "tbank.ru") }
    cache = ActiveSupport::Cache::MemoryStore.new
    Rails.stubs(:cache).returns(cache)

    AccountLogoBackfillJob.perform_now(batch_size: 1)
    assert_enqueued_with(job: AccountLogoFetchJob, args: [ first ])
    clear_enqueued_jobs

    AccountLogoBackfillJob.perform_now(batch_size: 1)
    assert_enqueued_jobs 1, only: AccountLogoFetchJob
    assert_enqueued_with(job: AccountLogoFetchJob, args: [ second ])
    clear_enqueued_jobs

    AccountLogoBackfillJob.perform_now(batch_size: 1)
    # Starts over after the last batch.
    assert_enqueued_with(job: AccountLogoFetchJob, args: [ first ])
  end

  test "queues a fetch on provider link and backfill when domain comes from the provider" do
    Account.update_all(institution_domain: nil)
    account = accounts(:depository)
    item = SimplefinItem.create!(family: account.family, name: "Fidelity", access_url: "https://user:pass@bridge.simplefin.org/simplefin")
    sfa = SimplefinAccount.create!(
      simplefin_item: item,
      account_id: "sfa-logo-test",
      account_type: "checking",
      name: "Checking",
      currency: "USD",
      current_balance: 1000,
      org_data: { "name" => "Fidelity", "url" => "https://www.fidelity.com" }
    )

    assert_enqueued_with(job: AccountLogoFetchJob, args: [ account ]) do
      AccountProvider.create!(account: account, provider: sfa)
    end
    clear_enqueued_jobs

    AccountLogoBackfillJob.perform_now

    assert_enqueued_jobs 1, only: AccountLogoFetchJob
    assert_enqueued_with(job: AccountLogoFetchJob, args: [ account ])
  end

  test "continues from where it stopped when the cache's default expiry is shorter than the gap between runs" do
    Account.update_all(institution_domain: nil)
    first, second = [ accounts(:depository), accounts(:credit_card) ].sort_by(&:id)
    [ first, second ].each { |account| account.update_columns(institution_domain: "tbank.ru") }
    Rails.stubs(:cache).returns(ActiveSupport::Cache::MemoryStore.new(expires_in: 1.day))

    AccountLogoBackfillJob.perform_now(batch_size: 1)
    clear_enqueued_jobs

    travel 6.days do
      AccountLogoBackfillJob.perform_now(batch_size: 1)
      assert_enqueued_with(job: AccountLogoFetchJob, args: [ second ])
    end
  end
end
