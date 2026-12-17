require "capybara/selenium/driver"

# Chrome 158 rejects the origin "*" that Capybara 3.40's reset! sends to
# Storage.clearDataForOrigin, so every system test errored in teardown. This
# wipes cookies browser-wide and storage for the app's origin; drop when fixed.
module ChromeStorageReset
  private

  def execute_cdp(cmd, params = {})
    return super unless cmd == "Storage.clearDataForOrigin" && params[:origin] == "*"

    super("Network.clearBrowserCookies")
    other_types = params[:storageTypes].to_s.split(",") - [ "cookies" ]
    origin = Capybara.current_session.server&.base_url
    return if other_types.empty? || origin.nil?

    super(cmd, origin: origin, storageTypes: other_types.join(","))
  end
end

Capybara::Selenium::Driver::ChromeDriver.prepend(ChromeStorageReset)
