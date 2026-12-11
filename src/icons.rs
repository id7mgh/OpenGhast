use image::imageops::FilterType;
use std::sync::OnceLock;

pub const APP_LOGO_PNG: &[u8] = include_bytes!("../assets/app-logo.png");

static DECODED_LOGO: OnceLock<image::RgbaImage> = OnceLock::new();

pub fn base_logo() -> &'static image::RgbaImage {
    DECODED_LOGO.get_or_init(|| {
        image::load_from_memory(APP_LOGO_PNG)
            .expect("embedded app-logo.png is valid PNG")
            .to_rgba8()
    })
}

/// Returns RGBA bytes scaled to `size x size` for `fastframe-tray`.
pub fn tray_icon_rgba(size: usize) -> Vec<u8> {
    let size_u32 = (size as u32).max(16);
    let img = base_logo();
    if img.width() == size_u32 && img.height() == size_u32 {
        return img.as_raw().clone();
    }
    image::imageops::resize(img, size_u32, size_u32, FilterType::Lanczos3).into_raw()
}

/// Returns `egui::IconData` for the native window icon.
pub fn viewport_icon() -> egui::IconData {
    let img = base_logo();
    let resized = image::imageops::resize(img, 64, 64, FilterType::Lanczos3);
    egui::IconData {
        rgba: resized.into_raw(),
        width: 64,
        height: 64,
    }
}

/// Returns `egui::ColorImage` for rendering the crisp header logo inside egui.
pub fn egui_logo_image() -> egui::ColorImage {
    let img = base_logo();
    let resized = image::imageops::resize(img, 64, 64, FilterType::Lanczos3);
    egui::ColorImage::from_rgba_unmultiplied([64, 64], resized.as_raw())
}
