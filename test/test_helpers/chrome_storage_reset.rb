require "capybara/selenium/driver"

# Capybara 3.40's ChromeDriver#reset! wipes cookies and localStorage between
# tests with one CDP call, Storage.clearDataForOrigin with origin "*". Chrome
# 158 rejects that wildcard ("invalid argument: * is not a valid URL"), so
# every system test errored in teardown. This sends the same wipe without the
# wildcard: cookies browser-wide, and localStorage for the app server's origin,
# the only origin these tests visit.
#
# Remove once a Capybara release stops sending "*".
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
