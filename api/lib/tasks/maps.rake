namespace :maps do
  desc "Lists each old GPX track in the Redis hash maps:tracks, with its Mapbox tileset and source. " \
       "CONFIRM_DELETE=yes deletes all of them, at Mapbox and in Redis. ⚠️ You cannot undo that."
  task tracks: :environment do
    key = "maps:tracks"
    api = "https://api.mapbox.com/tilesets/v1"
    username = ENV["MAPBOX_USERNAME"].presence
    token = ENV["MAPBOX_SECRET_TOKEN"].presence

    # ⚠️ The field of the hash is the id of the source, and the id of the tileset has the user name too. A
    # record that failed has no "tileset_id", but Mapbox can have its source or its tileset.
    tracks = $redis.hgetall(key).map do |id, json|
      record = JSON.parse(json) rescue {}
      { id: id, record: record, tileset: record["tileset_id"].presence || "#{username || '<MAPBOX_USERNAME>'}.#{id}" }
    end.sort_by { |track| track[:record]["uploaded_at"].to_s }

    puts "#{tracks.size} track(s) in #{key}."
    tracks.each do |track|
      record = track[:record]
      puts "", record["title"].presence || track[:id]
      puts "  status:   #{record['status']}, uploaded #{record['uploaded_at']}"
      puts "  tileset:  #{track[:tileset]}"
      puts "  source:   mapbox://tileset-source/#{track[:tileset].sub('.', '/')}"
    end
    puts

    next puts("Nothing was deleted. Give CONFIRM_DELETE=yes to delete all of them.") unless ENV["CONFIRM_DELETE"] == "yes"

    abort("Set MAPBOX_USERNAME and MAPBOX_SECRET_TOKEN.") if username.nil? || token.nil?

    # ⚠️ The two objects go before the record, and a 404 is a success. Thus a run that fails keeps the record,
    # and the next run tries it again. A delete of the tileset alone keeps its source at Mapbox.
    failed = tracks.reject do |track|
      [ "#{api}/#{track[:tileset]}", "#{api}/sources/#{track[:tileset].sub('.', '/')}" ].each do |url|
        response = HTTParty.delete(url, query: { access_token: token }, timeout: 30)
        raise "HTTP #{response.code}" unless response.success? || response.code == 404
      end
      $redis.hdel(key, track[:id])
      puts "Deleted #{track[:id]}."
      true
    rescue StandardError => e
      # ⚠️ The message of some errors contains the URL with the token.
      puts "Could not delete #{track[:id]}: #{e.message.gsub(token, '<token>')}"
      false
    end
    abort("#{failed.size} track(s) stay.") if failed.any?
  end
end
