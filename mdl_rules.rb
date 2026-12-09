# frozen_string_literal: true

rule "LNR001", "Line length (code blocks, tables, and headings only)" do # rubocop:disable Metrics/BlockLength
  tags :line_length
  aliases "line-length-nonprose"
  params line_length: 80

  check do |doc|
    # Lines that are part of a code block
    codeblock_lines = doc.find_type_elements(:codeblock).map do |e|
      start_line = doc.element_linenumber(e)
      (start_line..(start_line + e.value.lines.count)).to_a
    end.flatten

    # Lines that are part of a table
    locations = doc.elements
      .map { |e| [e.options[:location], e] }
      .reject { |l, _| l.nil? }
    table_lines = locations.map.with_index do |(l, e), i|
      if e.type == :table
        if i + 1 < locations.size
          (l..(locations[i + 1].first - 1)).to_a
        else
          (l..doc.lines.count).to_a
        end
      end
    end.flatten

    # Header lines
    header_lines = doc.find_type_elements(:header).map do |e|
      doc.element_linenumber(e)
    end

    # Lines that are a single word (e.g. bare URLs) are exempt, same as MD013
    single_word_lines = doc.matching_lines(/^\s*\S+$/)
    single_word_lines += doc.matching_lines(/^\s*(?:[-*+]|\d+[.)])\s+\S+$/)

    overlines = doc.matching_lines(/^.{#{params[:line_length]}}.+/)
    overlines -= single_word_lines

    allowed = codeblock_lines + table_lines + header_lines
    overlines & allowed
  end
end
