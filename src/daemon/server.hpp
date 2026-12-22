#pragma once

#include <functional>
#include <string>

// Answers commands on a Unix socket: one line in, one line out, per connection.
class CommandServer {
public:
    using Handler = std::function<std::string(const std::string& command)>;

    explicit CommandServer(std::string path) : path_(std::move(path)) {}
    CommandServer(const CommandServer&) = delete;
    CommandServer& operator=(const CommandServer&) = delete;
    ~CommandServer() { close(); }

    bool open(std::string* err);
    void serve_next(int timeout_ms, const Handler& handler);  // waits for a client, answers it
    void close();                                             // and removes the socket

private:
    std::string path_;
    int fd_ = -1;
};
