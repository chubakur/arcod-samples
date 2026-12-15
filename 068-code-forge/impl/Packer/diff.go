// The diff engine: the two manifests name the paths of each commit, the files
// themselves are objects. Every read of a Node-written object carries the
// "objects/" prefix, because the Go client reads the key verbatim (issue #93).
type forgeFile struct {
	Path  string `json:"path"`
	Lines int    `json:"lines"`
}

type forgeManifest struct {
	Files []forgeFile `json:"files"`
}

// forgeNL is a newline with no backslash escape in the generated source: the
// body emitter copies text verbatim, so a two-character escape would become a
// real line break inside the string literal.
var forgeNL = string(rune(10))

func forgePaths(io *arcodio.IO, key string) ([]string, error) {
	text, found, err := io.BlobGet("objects/" + key)
	if err != nil {
		return nil, err
	}
	if !found {
		return nil, nil
	}
	var parsed forgeManifest
	if err := json.Unmarshal([]byte(text), &parsed); err != nil {
		return nil, err
	}
	paths := make([]string, 0, len(parsed.Files))
	for _, file := range parsed.Files {
		if file.Path != "" {
			paths = append(paths, file.Path)
		}
	}
	sort.Strings(paths)
	return paths, nil
}

func forgeRead(io *arcodio.IO, key string) (string, bool, error) {
	return io.BlobGet("objects/" + key)
}

func forgeLines(text string) []string {
	if text == "" {
		return []string{}
	}
	lines := strings.Split(text, forgeNL)
	if len(lines) > 0 && lines[len(lines)-1] == "" {
		lines = lines[:len(lines)-1]
	}
	return lines
}

// forgeDiff is an LCS walk over two line lists: context lines keep a space,
// removals a minus, additions a plus. Files above the DP budget are reported
// as a full replacement, which is honest and still comparable.
func forgeDiff(base, head []string) ([]string, int, int) {
	n, m := len(base), len(head)
	if n*m > 250000 {
		out := make([]string, 0, n+m)
		for _, line := range base {
			out = append(out, "-"+line)
		}
		for _, line := range head {
			out = append(out, "+"+line)
		}
		return out, m, n
	}
	dp := make([][]int, n+1)
	for index := range dp {
		dp[index] = make([]int, m+1)
	}
	for i := n - 1; i >= 0; i-- {
		for j := m - 1; j >= 0; j-- {
			if base[i] == head[j] {
				dp[i][j] = dp[i+1][j+1] + 1
			} else if dp[i+1][j] >= dp[i][j+1] {
				dp[i][j] = dp[i+1][j]
			} else {
				dp[i][j] = dp[i][j+1]
			}
		}
	}
	out := make([]string, 0, n+m)
	added, removed := 0, 0
	i, j := 0, 0
	for i < n && j < m {
		if base[i] == head[j] {
			out = append(out, " "+base[i])
			i++
			j++
		} else if dp[i+1][j] >= dp[i][j+1] {
			out = append(out, "-"+base[i])
			removed++
			i++
		} else {
			out = append(out, "+"+head[j])
			added++
			j++
		}
	}
	for i < n {
		out = append(out, "-"+base[i])
		removed++
		i++
	}
	for j < m {
		out = append(out, "+"+head[j])
		added++
		j++
	}
	return out, added, removed
}

// forgeScan looks only at added lines: a secret that was already in the base
// is not this pull's finding, and a large file is not a finding by itself.
func forgeScan(path string, lines []string) []string {
	found := make([]string, 0, 4)
	for _, raw := range lines {
		if !strings.HasPrefix(raw, "+") {
			continue
		}
		line := strings.TrimPrefix(raw, "+")
		low := strings.ToLower(line)
		kind := ""
		if strings.Contains(line, "AKIA") {
			kind = "aws-key"
		} else if strings.Contains(line, "PRIVATE KEY") {
			kind = "private-key"
		} else if strings.Contains(low, "password=") || strings.Contains(low, "password =") {
			kind = "password"
		} else if strings.Contains(line, "TODO") {
			kind = "todo"
		} else if len(line) > 120 {
			kind = "long-line"
		}
		if kind == "" {
			continue
		}
		found = append(found, kind+"|"+path)
		if len(found) >= 6 {
			break
		}
	}
	return found
}

func opDiff(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	prID, _ := in["prId"].(string)
	repoID, _ := in["repoId"].(string)
	title, _ := in["title"].(string)
	author, _ := in["author"].(string)
	baseCommit, _ := in["baseCommitId"].(string)
	headCommit, _ := in["headCommitId"].(string)
	baseManifest, _ := in["baseManifestKey"].(string)
	headManifest, _ := in["headManifestKey"].(string)
	if prID == "" || repoID == "" || baseManifest == "" || headManifest == "" {
		return map[string]any{"ok": false, "skipped": true}, nil
	}

	basePaths, err := forgePaths(io, baseManifest)
	if err != nil {
		return nil, err
	}
	headPaths, err := forgePaths(io, headManifest)
	if err != nil {
		return nil, err
	}

	known := map[string]bool{}
	for _, path := range basePaths {
		known[path] = true
	}
	for _, path := range headPaths {
		known[path] = true
	}
	all := make([]string, 0, len(known))
	for path := range known {
		all = append(all, path)
	}
	sort.Strings(all)

	patch := make([]string, 0, 64)
	addedTotal, removedTotal, changed := 0, 0, 0
	findings := make([]string, 0, 4)
	for _, path := range all {
		baseText, baseFound, err := forgeRead(io, "commits/"+repoID+"/"+baseCommit+"/"+path)
		if err != nil {
			return nil, err
		}
		headText, headFound, err := forgeRead(io, "commits/"+repoID+"/"+headCommit+"/"+path)
		if err != nil {
			return nil, err
		}
		if !baseFound && !headFound {
			continue
		}
		lines, added, removed := forgeDiff(forgeLines(baseText), forgeLines(headText))
		if added == 0 && removed == 0 {
			continue
		}
		changed++
		addedTotal += added
		removedTotal += removed
		patch = append(patch, "diff --git a/"+path+" b/"+path)
		if baseFound {
			patch = append(patch, "--- a/"+path)
		} else {
			patch = append(patch, "--- /dev/null")
		}
		if headFound {
			patch = append(patch, "+++ b/"+path)
		} else {
			patch = append(patch, "+++ /dev/null")
		}
		patch = append(patch, "@@ -1,"+strconv.Itoa(len(forgeLines(baseText)))+" +1,"+strconv.Itoa(len(forgeLines(headText)))+" @@")
		if len(patch)+len(lines) > 5000 {
			patch = append(patch, "+... patch truncated ...")
			break
		}
		patch = append(patch, lines...)
		if headFound {
			findings = append(findings, forgeScan(path, lines)...)
		}
		if len(findings) >= 6 {
			findings = findings[:6]
		}
	}

	patchKey := "patches/" + prID + ".diff"
	body := strings.Join(patch, forgeNL)
	if body != "" {
		body += forgeNL
	}
	// The Node blob client reads "objects/<key>"; writing the prefix here is
	// what makes the download endpoint see the Go-written patch.
	if err := io.BlobPut("objects/"+patchKey, body, "text/x-diff"); err != nil {
		return nil, err
	}

	if _, err := io.QueuePublish("pr_diffed", map[string]any{
		"prId":         prID,
		"title":        title,
		"author":       author,
		"additions":    addedTotal,
		"deletions":    removedTotal,
		"filesChanged": changed,
		"findings":     strings.Join(findings, forgeNL),
		"patchKey":     patchKey,
	}); err != nil {
		return nil, err
	}
	return map[string]any{
		"ok":           true,
		"additions":    addedTotal,
		"deletions":    removedTotal,
		"filesChanged": changed,
		"findings":     len(findings),
	}, nil
}
