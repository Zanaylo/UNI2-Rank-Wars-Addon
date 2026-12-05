local t = require("tests.support.runner")
local ImVersion = require("src.domain.im_version")

t.suite("domain/im_version", function()
	t.test("parses tags with or without v and suffixes", function()
		t.assert_eq(ImVersion.clean("v1.0.3"), "1.0.3")
		t.assert_eq(ImVersion.clean("1.0.3-beta"), "1.0.3")
		t.assert_eq(ImVersion.clean(" 1.2 "), "1.2")
		t.assert_nil(ImVersion.clean("latest"))
		t.assert_nil(ImVersion.clean(nil))
	end)

	t.test("compares number by number", function()
		t.assert_eq(ImVersion.compare("1.0.2", "1.0.3"), -1)
		t.assert_eq(ImVersion.compare("1.0.10", "1.0.9"), 1)
		t.assert_eq(ImVersion.compare("1.0", "1.0.0"), 0)
		t.assert_eq(ImVersion.compare("v2.0.0", "1.9.9"), 1)
		t.assert_nil(ImVersion.compare("1.0.0", "dev"))
	end)

	t.test("picks the highest stable release", function()
		local best = ImVersion.latest_stable({
			{ tag_name = "v1.0.2", html_url = "https://github.com/x/r/1.0.2" },
			{ tag_name = "v1.1.0", prerelease = true },
			{ tag_name = "v1.0.4", draft = true },
			{ tag_name = "v1.0.3", html_url = "https://github.com/x/r/1.0.3" },
			{ tag_name = "nightly" },
		})
		t.assert_eq(best.version, "1.0.3")
		t.assert_eq(best.page, "https://github.com/x/r/1.0.3")
		t.assert_nil(ImVersion.latest_stable({}))
		t.assert_nil(ImVersion.latest_stable("nope"))
	end)
end)
