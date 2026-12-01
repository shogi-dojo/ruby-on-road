# Shared staging access for bin/board-deploy, bin/board-undeploy and bin/board-load.
#
# .env.board-staging (gitignored) holds:
#   SSH_HOST=<staging VPS address>       SSH_USER=root        SSH_PORT=22
#   GUARD='test "$(hostname)" = "vultr"' # must pass on the host before anything changes
#   REFUSE_HOST=<production address>     # never touched, whatever SSH_HOST says
#   BOARD_URL=<how k6 reaches the board> # e.g. https://staging-road.example.com
require "shellwords"

module Staging
  ENV_FILE = File.expand_path("../.env.board-staging", __dir__)

  module_function

  def read_env(path = ENV_FILE)
    abort "#{path} not found; see docs/server-poc.md" unless File.exist?(path)
    File.readlines(path, chomp: true).each_with_object({}) do |line, env|
      next if line.strip.empty? || line.lstrip.start_with?("#")
      key, value = line.split("=", 2)
      value = value.to_s.strip
      value = value[1..-2] if value.length >= 2 && ((value.start_with?("'") && value.end_with?("'")) ||
                                                    (value.start_with?('"') && value.end_with?('"')))
      env[key.strip] = value
    end
  end

  # Aborts unless the env names a host that is not the refused one.
  def check_target!(env, *required)
    (%w[SSH_HOST REFUSE_HOST] + required).each { |k| abort ".env.board-staging needs #{k}" if env[k].to_s.empty? }
    abort "SSH_HOST is REFUSE_HOST (production); refusing" if env["SSH_HOST"] == env["REFUSE_HOST"]
  end

  def ssh(env)
    ["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-p", env.fetch("SSH_PORT", "22"),
     "#{env.fetch("SSH_USER", "root")}@#{env["SSH_HOST"]}"]
  end

  # Runs GUARD on the host; aborts when it fails.
  def guard!(env)
    abort ".env.board-staging needs GUARD" if env["GUARD"].to_s.empty?
    return if system(*ssh(env), env["GUARD"])
    abort "GUARD failed on #{env["SSH_HOST"]}; nothing was changed"
  end

  # Runs a bash script on the host with `set -euo pipefail`, streaming its output.
  def run_script(env, script)
    reader, writer = IO.pipe
    pid = Process.spawn(*ssh(env), "bash -s", in: reader)
    reader.close
    writer.write("set -euo pipefail\n" + script)
    writer.close
    Process.wait(pid)
    $?.success?
  end
end
