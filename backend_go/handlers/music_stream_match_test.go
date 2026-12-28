package handlers

import "testing"

func TestIsStrictSoundCloudMatch(t *testing.T) {
	cases := []struct {
		name         string
		candTitle    string
		candArtist   string
		targetTitle  string
		targetArtist string
		want         bool
	}{
		{
			name:         "exact slowed+reverb match",
			candTitle:    "DARK AURA (Slowed + Reverb)",
			candArtist:   "DXXMVR",
			targetTitle:  "DARK AURA (Slowed + Reverb)",
			targetArtist: "DXXMVR - Topic",
			want:         true,
		},
		{
			name:         "reject normal version for slowed+reverb",
			candTitle:    "DARK AURA",
			candArtist:   "DXXMVR",
			targetTitle:  "DARK AURA (Slowed + Reverb)",
			targetArtist: "DXXMVR - Topic",
			want:         false,
		},
		{
			name:         "reject wrong artist with same title",
			candTitle:    "DARK AURA (Slowed + Reverb)",
			candArtist:   "RandomPhonk",
			targetTitle:  "DARK AURA (Slowed + Reverb)",
			targetArtist: "DXXMVR - Topic",
			want:         false,
		},
		{
			name:         "reject minecraft phonk for letsplay",
			candTitle:    "Minecraft Phonk",
			candArtist:   "DJ Test",
			targetTitle:  "Летсплей по Майнкрафту #12 Выживание",
			targetArtist: "SomeGamer",
			want:         false,
		},
		{
			name:         "reject remix when target is original",
			candTitle:    "Night Dancer (Remix)",
			candArtist:   "imase",
			targetTitle:  "Night Dancer",
			targetArtist: "imase",
			want:         false,
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			got := isStrictSoundCloudMatch(tc.candTitle, tc.candArtist, tc.targetTitle, tc.targetArtist)
			if got != tc.want {
				t.Fatalf("got %v, want %v (cand=%q/%q target=%q/%q)",
					got, tc.want, tc.candTitle, tc.candArtist, tc.targetTitle, tc.targetArtist)
			}
		})
	}
}
