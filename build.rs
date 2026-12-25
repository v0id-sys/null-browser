fn main() {
    #[cfg(windows)] app_icon();
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows") &&
        std::env::var("CARGO_CFG_TARGET_ENV").as_deref() == Ok("msvc") {
        let path = std::path::Path::new(&std::env::var("CARGO_MANIFEST_DIR").unwrap()).join("desktop.manifest");
        println!("cargo:rerun-if-changed=desktop.manifest");
        println!("cargo:rustc-link-arg=/MANIFEST:EMBED");
        println!("cargo:rustc-link-arg=/MANIFESTINPUT:{}",path.display());
    }
}

// Supersample the slashed mint ring at build time. No runtime icon library.
#[cfg(windows)]
fn app_icon(){
    use std::path::PathBuf;
    let out=PathBuf::from(std::env::var_os("OUT_DIR").unwrap()).join("alpine.ico");
    let mut file=vec![0u8,0,1,0,4,0];
    let mut images=Vec::new();
    for n in [16u32,32,48,64] {
        let mask_size=n*n.div_ceil(32)*4;
        let bytes=40+n*n*4+mask_size;
        file.extend([n as u8,n as u8,0,0,1,0,32,0]);
        file.extend(bytes.to_le_bytes());
        file.extend((70+images.len() as u32).to_le_bytes());
        for word in [40,n,2*n,0x00200001,0,n*n*4,0,0,0,0] {
            images.extend(word.to_le_bytes());
        }
        for y in (0..n).rev(){for x in 0..n {
            let mut coverage=0;
            let mut mint=0;
            for j in 0..4 {for i in 0..4{
                let u=(x as f32+(i as f32+0.5)/4.)/n as f32*2.-1.;
                let v=(y as f32+(j as f32+0.5)/4.)/n as f32*2.-1.;
                let dx=(u.abs()-0.51).max(0.);
                let dy=(v.abs()-0.51).max(0.);
                if dx*dx+dy*dy>0.44*0.44 {continue;}
                coverage+=1;
                let r=u*u+v*v;
                if (0.41*0.41..0.59*0.59).contains(&r) ||
                    ((u+v*0.67).abs()<0.101 && v.abs()<0.673) {mint+=1;}
            }}
            let c=|dark:i32,bright:i32| ((dark*(coverage-mint)+bright*mint)/coverage.max(1)) as u8;
            images.extend([c(39,203),c(29,228),c(21,116),(coverage*255/16) as u8]);
        }}
        images.resize(images.len()+mask_size as usize,0);
    }
    file.extend(images);
    std::fs::write(&out,file).unwrap();
    winresource::WindowsResource::new()
        .set_icon(out.to_str().unwrap())
        .set("ProductName","v0id Browser")
        .set("FileDescription","v0id Browser • Alpine")
        .compile().expect("embed browser icon");
}
