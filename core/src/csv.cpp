#include <fstream>
#include <sstream>

#include "skjald/data.h"

namespace skj {

static std::string trim(const std::string& s) {
    size_t a = s.find_first_not_of(" \t\r"), b = s.find_last_not_of(" \t\r");
    return a == std::string::npos ? "" : s.substr(a, b - a + 1);
}

static std::vector<std::string> splitLine(const std::string& line) {
    std::vector<std::string> cells;
    std::string cell;
    bool quoted = false;
    for (char c : line) {
        if (c == '"') {
            quoted = !quoted;
        } else if (c == ',' && !quoted) {
            cells.push_back(trim(cell));
            cell.clear();
        } else {
            cell += c;
        }
    }
    cells.push_back(trim(cell));
    return cells;
}

bool parseCsv(const std::string& text, std::vector<CsvRow>& out, std::string& error) {
    std::istringstream in(text);
    std::string line;
    std::vector<std::string> header;
    int lineNo = 0;
    while (std::getline(in, line)) {
        ++lineNo;
        std::string t = trim(line);
        if (t.empty() || t[0] == '#') continue;
        auto cells = splitLine(t);
        if (header.empty()) {
            header = cells;
            continue;
        }
        if (cells.size() != header.size()) {
            error = "line " + std::to_string(lineNo) + ": expected " + std::to_string(header.size()) +
                    " cells, got " + std::to_string(cells.size());
            return false;
        }
        CsvRow row;
        for (size_t i = 0; i < cells.size(); ++i) row[header[i]] = cells[i];
        out.push_back(std::move(row));
    }
    return true;
}

bool readFile(const std::string& path, std::string& out) {
    std::ifstream f(path, std::ios::binary);
    if (!f) return false;
    std::ostringstream ss;
    ss << f.rdbuf();
    out = ss.str();
    return true;
}

}  // namespace skj
