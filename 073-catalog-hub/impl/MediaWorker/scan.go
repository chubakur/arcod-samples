// PNG and JPEG are recognised from their own headers; the dimensions come
// from the IHDR or the SOF segment, not from an image library. A file that is
// neither is stored as rejected with a reason, never retried forever.
func opScan(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	mediaID, _ := in["mediaId"].(string)
	productID, _ := in["productId"].(string)
	key, _ := in["key"].(string)
	contentType, _ := in["contentType"].(string)
	name, _ := in["name"].(string)
	if mediaID == "" || key == "" {
		return map[string]any{"ok": false, "skipped": true}, nil
	}

	data, found, err := io.BlobGetBytes(key)
	if err != nil {
		return nil, err
	}
	if !found {
		return publishVerdict(io, mediaID, productID, key, "", 0, 0, 0, false, "missing", name, contentType)
	}

	accepted := false
	reason := "unsupported media"
	width := 0
	height := 0
	if len(data) >= 24 && data[0] == 0x89 && data[1] == 0x50 && data[2] == 0x4e && data[3] == 0x47 && data[4] == 0x0d && data[5] == 0x0a && data[6] == 0x1a && data[7] == 0x0a {
		accepted = true
		reason = "png"
		width = int(data[16])<<24 | int(data[17])<<16 | int(data[18])<<8 | int(data[19])
		height = int(data[20])<<24 | int(data[21])<<16 | int(data[22])<<8 | int(data[23])
	} else if len(data) >= 4 && data[0] == 0xff && data[1] == 0xd8 && data[2] == 0xff {
		accepted = true
		reason = "jpeg"
		i := 2
		for i+9 < len(data) {
			if data[i] != 0xff {
				i++
				continue
			}
			marker := data[i+1]
			if marker == 0xd8 || marker == 0xd9 || marker == 0x01 || (marker >= 0xd0 && marker <= 0xd7) {
				i += 2
				continue
			}
			length := int(data[i+2])<<8 | int(data[i+3])
			if length < 2 {
				break
			}
			if marker >= 0xc0 && marker <= 0xcf && marker != 0xc4 && marker != 0xc8 && marker != 0xcc {
				height = int(data[i+5])<<8 | int(data[i+6])
				width = int(data[i+7])<<8 | int(data[i+8])
				break
			}
			i += 2 + length
		}
	}

	hash, err := io.Digest("sha256", string(data))
	if err != nil {
		return nil, err
	}
	return publishVerdict(io, mediaID, productID, key, hash, width, height, len(data), accepted, reason, name, contentType)
}

func publishVerdict(io *arcodio.IO, mediaID, productID, key, hash string, width, height, bytes int, accepted bool, reason, name, contentType string) (any, error) {
	manifestKey := "derived/" + mediaID + ".json"
	manifest := fmt.Sprintf("{\"mediaId\":%q,\"productId\":%q,\"sourceKey\":%q,\"name\":%q,\"contentType\":%q,\"sha256\":%q,\"width\":%d,\"height\":%d,\"bytes\":%d,\"accepted\":%t,\"reason\":%q}",
		mediaID, productID, key, name, contentType, hash, width, height, bytes, accepted, reason)
	if err := io.BlobPut(manifestKey, manifest, "application/json"); err != nil {
		return nil, err
	}
	if _, err := io.QueuePublish("media_ready", map[string]any{
		"mediaId":   mediaID,
		"productId": productID,
		"key":       manifestKey,
		"hash":      hash,
		"width":     width,
		"height":    height,
		"bytes":     bytes,
		"accepted":  accepted,
		"reason":    reason,
	}); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true, "mediaId": mediaID, "accepted": accepted, "width": width, "height": height, "hash": hash}, nil
}
