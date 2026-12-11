# frozen_string_literal: true

# Road follows Semantic Versioning (https://semver.org): MAJOR for breaking changes to
# the app-facing API (routes, Request, Response, Road::Server, Road::SQLite), MINOR for
# compatible features, PATCH for fixes. Before 1.0.0, MINOR may break. Record each
# release in CHANGELOG.md and cut it with bin/release, which tags vX.Y.Z.
class Road
  VERSION = "0.3.2"
  # The Spinel revision this release is verified on: bin/probe tests against it and
  # bin/road-build refuses any other.
  SPINEL = "c12e1d7d8c8bb7a70fe3f1b9737e17f13d54606c"
end
