require "json"
require "open3"

env = {
  "WEBDAV_URL" => "http://100.110.80.108:8080",
  "WEBDAV_USER" => "bot",
  "WEBDAV_PASS" => "bot"
}

stdin, stdout, stderr, wait_thr = Open3.popen3(env, "/Users/vds/bin/webdav-mcp")

init = {
  jsonrpc: "2.0",
  id: 1,
  method: "initialize",
  params: {
    protocolVersion: "2024-11-05",
    capabilities: {},
    clientInfo: {
      name: "PiChatProbe",
      version: "1.0"
    }
  }
}

stdin.puts(JSON.generate(init))
stdin.flush

ready = IO.select([stdout, stderr], nil, nil, 10)
if ready.nil?
  puts "TIMEOUT waiting for initialize"
  exit 0
end

ready[0].each do |io|
  label = io == stdout ? "STDOUT" : "STDERR"
  line = io.gets
  puts "#{label}:#{line}" if line
end

notify = {
  jsonrpc: "2.0",
  method: "notifications/initialized"
}
stdin.puts(JSON.generate(notify))
stdin.flush

list = {
  jsonrpc: "2.0",
  id: 2,
  method: "tools/list",
  params: {}
}
stdin.puts(JSON.generate(list))
stdin.flush

4.times do
  ready = IO.select([stdout, stderr], nil, nil, 2)
  break if ready.nil?

  ready[0].each do |io|
    label = io == stdout ? "STDOUT" : "STDERR"
    line = io.gets
    puts "#{label}:#{line}" if line
  end
end

Process.kill("TERM", wait_thr.pid)
