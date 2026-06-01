require "json"
require "open3"

stdin, stdout, stderr, wait_thr = Open3.popen3("/Users/vds/bin/webdav-mcp")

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

3.times do
  ready = IO.select([stdout, stderr], nil, nil, 2)
  break if ready.nil?

  ready[0].each do |io|
    label = io == stdout ? "STDOUT" : "STDERR"
    line = io.gets
    puts "#{label}:#{line}" if line
  end
end

Process.kill("TERM", wait_thr.pid) rescue nil
