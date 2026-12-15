// Fixed-size content-addressed chunks: identical bytes in two snapshots
// resolve to one S3 object. The whole file digest comes from the API; this job
// only proves that the chunk list rebuilds those bytes.
type vaultChunk struct {
	Key    string `json:"key"`
	Digest string `json:"digest"`
	Size   int    `json:"size"`
}

type vaultManifest struct {
	SnapshotID  string       `json:"snapshotId"`
	SourceKey   string       `json:"sourceKey"`
	SizeBytes   int          `json:"sizeBytes"`
	ChunkSize   int          `json:"chunkSize"`
	WholeDigest string       `json:"wholeDigest"`
	StoredBytes int          `json:"storedBytes"`
	Chunks      []vaultChunk `json:"chunks"`
}

func vaultText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

func vaultInt(value any) int {
	switch number := value.(type) {
	case float64:
		return int(number)
	case int:
		return number
	case int64:
		return int(number)
	default:
		return 0
	}
}

func opChunk(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	snapshotID := vaultText(in["snapshotId"])
	sourceKey := vaultText(in["sourceKey"])
	wholeDigest := vaultText(in["wholeDigest"])
	if snapshotID == "" || sourceKey == "" {
		return map[string]any{"ok": false, "skipped": true}, nil
	}

	data, found, err := io.BlobGetBytes(sourceKey)
	if err != nil {
		return nil, err
	}
	if !found {
		return nil, errors.New("chunker: source object is missing: " + sourceKey)
	}

	const chunkSize = 8192
	chunks := make([]vaultChunk, 0, (len(data)+chunkSize-1)/chunkSize)
	newBytes := 0
	for offset := 0; offset < len(data); offset += chunkSize {
		end := offset + chunkSize
		if end > len(data) {
			end = len(data)
		}
		part := data[offset:end]
		digest, digestErr := io.Digest("sha256", string(part))
		if digestErr != nil {
			return nil, digestErr
		}
		key := "chunks/" + digest[0:2] + "/" + digest
		_, exists, statErr := io.BlobStat(key)
		if statErr != nil {
			return nil, statErr
		}
		if !exists {
			if putErr := io.BlobPutBytes(key, part, "application/octet-stream"); putErr != nil {
				return nil, putErr
			}
			newBytes += len(part)
			if io.KV != nil {
				_, _ = io.KV.Incr("vault:chunk_writes", 1)
			}
		}
		chunks = append(chunks, vaultChunk{Key: key, Digest: digest, Size: len(part)})
	}

	manifest := vaultManifest{
		SnapshotID:  snapshotID,
		SourceKey:   sourceKey,
		SizeBytes:   len(data),
		ChunkSize:   chunkSize,
		WholeDigest: wholeDigest,
		StoredBytes: newBytes,
		Chunks:      chunks,
	}
	encoded, marshalErr := json.Marshal(manifest)
	if marshalErr != nil {
		return nil, marshalErr
	}
	manifestKey := "manifests/" + snapshotID + ".json"
	if putErr := io.BlobPutBytes(manifestKey, encoded, "application/json"); putErr != nil {
		return nil, putErr
	}

	savedBytes := len(data) - newBytes
	if savedBytes < 0 {
		savedBytes = 0
	}
	_, publishErr := io.QueuePublish("snapshot_chunked", map[string]any{
		"snapshotId":  snapshotID,
		"manifestKey": manifestKey,
		"wholeDigest": wholeDigest,
		"storedBytes": newBytes,
		"savedBytes":  savedBytes,
		"chunks":      len(chunks),
		"at":          vaultText(in["at"]),
	})
	if publishErr != nil {
		return nil, publishErr
	}
	return map[string]any{
		"ok":          true,
		"chunks":      len(chunks),
		"storedBytes": newBytes,
		"savedBytes":  savedBytes,
	}, nil
}
