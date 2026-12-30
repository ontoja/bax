use anyhow::{Context, Result, bail};
use image::codecs::jpeg::JpegEncoder;
use image::imageops::{FilterType, overlay};
use image::{DynamicImage, ImageFormat, ImageReader, Limits, Rgb, RgbImage};
use std::io::Cursor;

pub const MOST: usize = 6;
const SIDE: u32 = 1568;
const GAP: u32 = 12;

pub fn jpeg(pictures: &[Vec<u8>]) -> Result<Vec<u8>> {
    let small = |image: &DynamicImage| image.width().max(image.height()) <= SIDE;
    let mut read = Vec::new();
    for bytes in pictures.iter().take(MOST) {
        read.push(open(bytes)?);
    }
    let sheet = match read.as_slice() {
        [] => bail!("no picture came back"),
        [(ImageFormat::Jpeg, image)] if small(image) => return Ok(pictures[0].clone()),
        [(_, image)] => flat(image, SIDE),
        many => sheet(many.iter().map(|(_, image)| image).collect()),
    };
    let mut out = Vec::new();
    JpegEncoder::new_with_quality(&mut out, 86).encode_image(&sheet)?;
    Ok(out)
}

pub fn columns(count: usize) -> usize {
    match count {
        0 | 1 => 1,
        2..=4 => 2,
        _ => 3,
    }
}

fn open(bytes: &[u8]) -> Result<(ImageFormat, DynamicImage)> {
    let mut reader = ImageReader::new(Cursor::new(bytes)).with_guessed_format()?;
    let format = reader.format().context("unknown picture format")?;
    let mut limits = Limits::default();
    limits.max_image_width = Some(16_000);
    limits.max_image_height = Some(16_000);
    limits.max_alloc = Some(400_000_000);
    reader.limits(limits);
    Ok((format, reader.decode()?))
}

fn flat(image: &DynamicImage, side: u32) -> RgbImage {
    let image = match image.width().max(image.height()) > side {
        true => image.resize(side, side, FilterType::Triangle),
        false => image.clone(),
    };
    let mut out = RgbImage::from_pixel(image.width(), image.height(), Rgb([255; 3]));
    for (to, from) in out.pixels_mut().zip(image.to_rgba8().pixels()) {
        let alpha = u32::from(from[3]);
        for at in 0..3 {
            to[at] = ((u32::from(from[at]) * alpha + 255 * (255 - alpha)) / 255) as u8;
        }
    }
    out
}

fn sheet(images: Vec<&DynamicImage>) -> RgbImage {
    let across = columns(images.len()) as u32;
    let side = (SIDE - GAP * (across - 1)) / across;
    let cells: Vec<RgbImage> = images.into_iter().map(|image| flat(image, side)).collect();
    let wide = cells.iter().map(|c| c.width()).max().unwrap_or(1);
    let tall = cells.iter().map(|c| c.height()).max().unwrap_or(1);
    let down = (cells.len() as u32).div_ceil(across);
    let size = |cell: u32, count: u32| cell * count + GAP * (count - 1);
    let mut out = RgbImage::from_pixel(size(wide, across), size(tall, down), Rgb([255; 3]));
    for (at, cell) in cells.iter().enumerate() {
        let (x, y) = (at as u32 % across, at as u32 / across);
        overlay(
            &mut out,
            cell,
            i64::from(x * (wide + GAP)),
            i64::from(y * (tall + GAP)),
        );
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::{Rgba, RgbaImage};

    fn png(width: u32, height: u32, color: [u8; 4]) -> Vec<u8> {
        let mut out = Cursor::new(Vec::new());
        RgbaImage::from_pixel(width, height, Rgba(color))
            .write_to(&mut out, ImageFormat::Png)
            .unwrap();
        out.into_inner()
    }

    #[test]
    fn a_big_png_becomes_a_smaller_jpeg() {
        let made = jpeg(&[png(3000, 1500, [0, 0, 0, 0])]).unwrap();
        let (format, image) = open(&made).unwrap();
        assert_eq!(format, ImageFormat::Jpeg);
        assert_eq!((image.width(), image.height()), (1568, 784));
        assert!(image.to_rgb8().get_pixel(5, 5)[0] > 250);
        assert_eq!(jpeg(std::slice::from_ref(&made)).unwrap(), made);
    }

    #[test]
    fn several_pictures_share_one_sheet() {
        let red = png(400, 300, [255, 0, 0, 255]);
        let blue = png(400, 300, [0, 0, 255, 255]);
        let (_, image) = open(&jpeg(&[red.clone(), red, blue]).unwrap()).unwrap();
        assert_eq!((image.width(), image.height()), (812, 612));
        assert!(image.to_rgb8().get_pixel(100, 500)[2] > 200);
    }

    #[test]
    fn broken_pictures_are_refused() {
        assert!(jpeg(&[b"not a picture".to_vec()]).is_err());
        assert!(jpeg(&[]).is_err());
    }
}
