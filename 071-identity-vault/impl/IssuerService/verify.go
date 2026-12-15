func opVerify(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	token, _ := in["token"].(string)
	parts := strings.Split(token, ".")
	if len(parts) != 3 {
		return map[string]any{"valid": false, "userId": "", "expiresAt": 0}, nil
	}
	exp, convErr := strconv.ParseInt(parts[1], 10, 64)
	if convErr != nil {
		return map[string]any{"valid": false, "userId": "", "expiresAt": 0}, nil
	}
	expected, err := io.Hmac("sha256", tokenSecret, parts[0]+"."+parts[1])
	if err != nil {
		return nil, err
	}
	valid := expected == parts[2] && exp > time.Now().Unix()
	return map[string]any{"valid": valid, "userId": parts[0], "expiresAt": exp}, nil
}
