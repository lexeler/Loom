use super::APARTMENT;
use std::{ptr::copy_nonoverlapping, sync::LazyLock};
use windows::{
    Globalization::Language,
    Graphics::Imaging::{BitmapPixelFormat, SoftwareBitmap},
    Media::Ocr::OcrEngine,
    Storage::Streams::Buffer,
    Win32::{Foundation::E_INVALIDARG, System::WinRT::IBufferByteAccess},
    core::{HSTRING, Interface, Result},
};

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Place {
    pub x: f32,
    pub y: f32,
    pub width: f32,
    pub height: f32,
}

#[derive(Debug, Default)]
pub struct Page {
    pub angle: f64,
    pub lines: Vec<Vec<(String, Place)>>,
}

pub fn languages() -> Result<Vec<String>> {
    LazyLock::force(&APARTMENT);
    let mut found = Vec::new();
    if let Ok(engine) = OcrEngine::TryCreateFromUserProfileLanguages() {
        found.push(engine.RecognizerLanguage()?.LanguageTag()?.to_string());
    }
    for language in OcrEngine::AvailableRecognizerLanguages()? {
        let tag = language.LanguageTag()?.to_string();
        if !found.contains(&tag) {
            found.push(tag);
        }
    }
    Ok(found)
}

pub fn maximum_side() -> Result<u32> {
    LazyLock::force(&APARTMENT);
    OcrEngine::MaxImageDimension()
}

pub fn read(language: &str, gray: &[u8], width: u32, height: u32) -> Result<Page> {
    let side = maximum_side()?;
    if width == 0 || height == 0 || width > side || height > side || u64::from(width) * u64::from(height) != gray.len() as u64 {
        return Err(E_INVALIDARG.into());
    }
    let engine = OcrEngine::TryCreateFromLanguage(&Language::CreateLanguage(&HSTRING::from(language))?)?;
    let length = gray.len() as u32;
    let buffer = Buffer::Create(length)?;
    unsafe { copy_nonoverlapping(gray.as_ptr(), buffer.cast::<IBufferByteAccess>()?.Buffer()?, gray.len()) };
    buffer.SetLength(length)?;
    let picture = SoftwareBitmap::CreateCopyFromBuffer(&buffer, BitmapPixelFormat::Gray8, width as i32, height as i32)?;
    let result = engine.RecognizeAsync(&picture)?.join()?;
    let mut page = Page { angle: result.TextAngle().and_then(|angle| angle.Value()).unwrap_or_default(), ..Default::default() };
    for line in result.Lines()? {
        let mut words = Vec::new();
        for word in line.Words()? {
            let place = word.BoundingRect()?;
            words.push((word.Text()?.to_string(), Place { x: place.X, y: place.Y, width: place.Width, height: place.Height }));
        }
        page.lines.push(words);
    }
    Ok(page)
}

#[cfg(test)]
mod tests {
    use super::*;
    use windows::Win32::Graphics::Gdi::{
        ANTIALIASED_QUALITY, BI_RGB, BITMAPINFO, BITMAPINFOHEADER, CLIP_DEFAULT_PRECIS, CreateCompatibleDC, CreateDIBSection, CreateFontW, DEFAULT_CHARSET, DIB_RGB_COLORS,
        DeleteDC, DeleteObject, GdiFlush, OUT_DEFAULT_PRECIS, SelectObject, SetBkMode, SetTextColor, TRANSPARENT, TextOutW,
    };
    use windows::core::w;
    use windows::Win32::Foundation::COLORREF;

    const WIDTH: u32 = 900;
    const HEIGHT: u32 = 300;

    fn picture(lines: &[&str]) -> Vec<u8> {
        unsafe {
            let context = CreateCompatibleDC(None);
            let header = BITMAPINFOHEADER {
                biSize: size_of::<BITMAPINFOHEADER>() as u32,
                biWidth: WIDTH as i32,
                biHeight: -(HEIGHT as i32),
                biPlanes: 1,
                biBitCount: 32,
                biCompression: BI_RGB.0,
                ..Default::default()
            };
            let mut bits = std::ptr::null_mut();
            let bitmap = CreateDIBSection(Some(context), &BITMAPINFO { bmiHeader: header, ..Default::default() }, DIB_RGB_COLORS, &mut bits, None, 0).unwrap();
            let font = CreateFontW(-44, 0, 0, 0, 400, 0, 0, 0, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, ANTIALIASED_QUALITY, 0, w!("Arial"));
            let old = [SelectObject(context, bitmap.into()), SelectObject(context, font.into())];
            SetBkMode(context, TRANSPARENT);
            SetTextColor(context, COLORREF(0xFF_FFFF));
            for (row, line) in lines.iter().enumerate() {
                let _ = TextOutW(context, 100, 60 + 80 * row as i32, &line.encode_utf16().collect::<Vec<_>>());
            }
            let _ = GdiFlush();
            let gray = std::slice::from_raw_parts(bits.cast::<u8>(), (WIDTH * HEIGHT * 4) as usize).chunks_exact(4).map(|pixel| 255 - pixel[1]).collect();
            for object in old {
                SelectObject(context, object);
            }
            let _ = (DeleteObject(bitmap.into()), DeleteObject(font.into()), DeleteDC(context));
            gray
        }
    }

    fn words(page: &Page) -> Vec<String> {
        page.lines.iter().map(|line| line.iter().map(|word| word.0.as_str()).collect::<Vec<_>>().join(" ")).collect()
    }

    #[test]
    fn drawn_words_are_read_where_they_are() -> Result<()> {
        let installed = languages()?;
        let samples = [("en", ["The quick brown fox", "jumps over 13 lazy dogs"]), ("ru", ["Привет, это проверка", "Открыть Settings 2026"])];
        for (language, lines) in samples {
            let Some(tag) = installed.iter().find(|tag| tag.starts_with(language)) else { continue };
            let page = read(tag, &picture(&lines), WIDTH, HEIGHT)?;
            assert_eq!(words(&page), lines);
            assert!(page.angle.abs() < 1.);
            for (row, line) in page.lines.iter().enumerate() {
                let top = 60. + 80. * row as f32;
                assert!((95. ..115.).contains(&line[0].1.x) && line.iter().all(|(_, place)| place.y >= top - 5. && place.y + place.height <= top + 60.), "{line:?}");
            }
        }
        Ok(())
    }

    #[test]
    fn an_empty_picture_has_no_lines() -> Result<()> {
        for tag in languages()? {
            for (width, height) in [(1, 1), (300, 200)] {
                assert!(read(&tag, &vec![255; (width * height) as usize], width, height)?.lines.is_empty());
            }
        }
        Ok(())
    }

    #[test]
    fn wrong_sizes_and_languages_are_refused() -> Result<()> {
        let side = maximum_side()?;
        for (length, width, height) in [(0, 0, 0), (3, 2, 2), (5, 2, 2), (side as usize + 1, side + 1, 1), (4, u32::MAX, u32::MAX)] {
            assert!(read("en-US", &vec![0; length], width, height).is_err());
        }
        for language in ["", "not a language", "tlh"] {
            assert!(read(language, &[0; 100], 10, 10).is_err());
        }
        Ok(())
    }
}
