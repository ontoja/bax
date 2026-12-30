#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Mood {
    Idle,
    Think,
    Work,
    Ask,
    Happy,
    Error,
    Sleep,
}

const BODY: [&str; 3] = ["###########", "###########", "###########"];
const WAVES: [[&str; 2]; 2] = [
    ["###.###.###", ".#...#...#."],
    ["#.###.###.#", "...#...#..."],
];

fn eyes(mood: Mood, tick: u64) -> [&'static str; 3] {
    let open = ["##..###..##", "##..###..##", "###########"];
    let closed = ["###########", "#...###...#", "###########"];
    match mood {
        Mood::Idle if tick % 36 == 35 => closed,
        Mood::Idle | Mood::Ask => open,
        Mood::Think => match (tick / 6) % 4 {
            0 => ["#..###..###", "#..###..###", "###########"],
            1 | 3 => open,
            _ => ["###..###..#", "###..###..#", "###########"],
        },
        Mood::Work => match (tick / 3) % 2 {
            0 => ["###########", "#..###..###", "#..###..###"],
            _ => ["###########", "###..###..#", "###..###..#"],
        },
        Mood::Happy => ["##.#####.##", "#.#.###.#.#", "###########"],
        Mood::Error => ["#.#.###.#.#", "##.#####.##", "#.#.###.#.#"],
        Mood::Sleep => closed,
    }
}

pub fn big(mood: Mood, tick: u64) -> Vec<String> {
    let floating = matches!(mood, Mood::Think | Mood::Work);
    let wave = if matches!(mood, Mood::Sleep | Mood::Error) {
        0
    } else {
        (tick / 4) as usize % 2
    };
    let raised = floating && (tick / 5).is_multiple_of(2);
    let mut pixels: Vec<&str> = Vec::new();
    if !raised {
        pixels.push("...........");
    }
    pixels.extend(["...#####...", ".#########.", BODY[0]]);
    pixels.extend(eyes(mood, tick));
    pixels.extend(&BODY[..2]);
    pixels.extend(WAVES[wave]);
    if raised {
        pixels.push("...........");
    }
    blocks(&pixels)
}

pub fn small(mood: Mood, tick: u64) -> Vec<String> {
    let face = match mood {
        Mood::Idle if tick % 36 == 35 => ["#######", "#######"],
        Mood::Idle | Mood::Ask => ["#######", "##.#.##"],
        Mood::Think => match (tick / 6) % 4 {
            0 => ["#.#.###", "#######"],
            1 | 3 => ["##.#.##", "#######"],
            _ => ["###.#.#", "#######"],
        },
        Mood::Work => match (tick / 3) % 2 {
            0 => ["#######", "#.#.###"],
            _ => ["#######", "###.#.#"],
        },
        Mood::Happy => ["##.#.##", "#.###.#"],
        Mood::Error => ["#.###.#", "##.#.##"],
        Mood::Sleep => ["#######", "#######"],
    };
    let still = matches!(mood, Mood::Sleep | Mood::Error);
    let tail = if still || (tick / 4).is_multiple_of(2) {
        "#.#.#.#"
    } else {
        ".#.#.#."
    };
    blocks(&[".#####.", face[0], face[1], "#######", "#######", tail])
}

fn blocks(pixels: &[&str]) -> Vec<String> {
    pixels
        .chunks(2)
        .map(|pair| {
            let lower = pair.get(1).copied().unwrap_or("");
            pair[0]
                .chars()
                .enumerate()
                .map(
                    |(i, top)| match (top == '#', lower.as_bytes().get(i) == Some(&b'#')) {
                        (true, true) => '█',
                        (true, false) => '▀',
                        (false, true) => '▄',
                        (false, false) => ' ',
                    },
                )
                .collect()
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn frames_keep_their_size() {
        for mood in [
            Mood::Idle,
            Mood::Think,
            Mood::Work,
            Mood::Ask,
            Mood::Happy,
            Mood::Error,
            Mood::Sleep,
        ] {
            for tick in 0..80 {
                let big = big(mood, tick);
                assert_eq!(big.len(), 6);
                assert!(big.iter().all(|r| r.chars().count() == 11));
                let small = small(mood, tick);
                assert_eq!(small.len(), 3);
                assert!(small.iter().all(|r| r.chars().count() == 7));
            }
        }
    }
}
