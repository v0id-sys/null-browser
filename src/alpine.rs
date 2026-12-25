// Original static pixel landscape. A fixed 1.5 MiB buffer, allocated on the start
// page only. BGRX pixels are sent directly to a top-down Windows DIB.
pub const W: usize = 864;
pub const H: usize = 480;

fn mix(a: u32, b: u32, t: f32) -> u32 {
    let k = (t.clamp(0.,1.)*256.) as u32;
    let channel = |shift: u32| (((a >> shift) & 255)*(256-k) + ((b >> shift)&255)*k) >> 8;
    channel(16)<<16 | channel(8)<<8 | channel(0)
}
fn random(mut key: u32) -> u32 {
    key ^= key >> 16;
    key = key.wrapping_mul(0x7feb352d);
    key ^= key >> 15;
    key = key.wrapping_mul(0x846ca68b);
    key ^ (key >> 16)
}
fn noise(x: usize, period: usize, seed: u32) -> f32 {
    let i=(x/period) as u32;
    let f=(x%period) as f32/period as f32;
    let v=|n:u32| (random(seed+n)&1023) as f32 / 1023.0 - 0.5;
    v(i)*(1.-f)+v(i+1)*f
}
fn ridge(x:usize, points:&[(usize,i32)],seed:u32) -> i32 {
    let pair=points.windows(2).find(|p|x<=p[1].0).unwrap();
    let ((l,a),(r,b))=(pair[0],pair[1]);
    let base=a+(b-a)*(x-l) as i32/(r-l) as i32;
    base+(noise(x,29,seed)*14.+noise(x,9,seed+71)*7.+noise(x,3,seed+119)*3.) as i32
}
fn pine(pixels: &mut [u32],x:i32,base:i32,h:i32,col:u32) {
    for k in 0..h {
        let y=base-h+k;
        if !(0..H as i32).contains(&y) {continue;}
        let jag=(random((x*113+k/2) as u32)%5) as i32;
        let span=(k*(9+jag)/75 - (k%(3+h/14))/3).max(0);
        let l=(x-span).max(0) as usize;
        let r=(x+span+1).min(W as i32) as usize;
        pixels[y as usize*W+l..y as usize*W+r].fill(col);
    }
}
pub fn render() -> Vec<u32> {
    let mut px=vec![0;W*H];
    let sky=[(0,0x0e111d),(112,0x151c32),(218,0x223457),(291,0x416777),
        (329,0x7eb0aa),(354,0xf6bf94),(400,0x805f7d),(480,0x213043)];
    for y in 0..H {
        let p=sky.windows(2).find(|p|y<=p[1].0).unwrap();
        let a=mix(p[0].1,p[1].1,(y-p[0].0) as f32/(p[1].0-p[0].0) as f32);
        px[y*W..y*W+W].fill(a);
    }
    for x in 0..W {
        let u=x as f32/W as f32;
        let bend=(u*7.2+1.1).sin()*57. + (u*16.).sin()*16.;
        let peak=180.+bend+noise(x,100,124)*32.;
        let ribbon=(0.23+noise(x,18,54)*0.11+noise(x,4,543)*0.045)*(0.65+(u*6.3).cos()*0.35);
        for y in 0..340 {
            let i=y*W+x;
            let dist=peak-y as f32;
            let light=if dist>0. {(1.-dist/145.).max(0.).powi(2)} else {(1.+dist/27.).max(0.).powi(2)};
            px[i]=mix(px[i],0x51fcd8,light*ribbon);
        }
    }
    for n in 0..490 {
        let x=(random(1234+n)%W as u32) as usize;
        let y=(random(5345+n)%265) as usize;
        let i=y*W+x;
        let star=0.12+(random(n+873)%60) as f32/100.;
        px[i]=mix(px[i],0xd2ecff,star);
        if n%35==0 && x>0 && y>0 && x<W-1 {
            for j in [i-1,i+1,i-W,i+W] {px[j]=mix(px[j],0xd2ecff,star*0.42);}
        }
    }
    for y in 36..170i32 {for x in 631..765i32 {
        let d=(x-698).pow(2)+(y-103).pow(2);
        let i=y as usize*W+x as usize;
        px[i]=mix(px[i],0xbee4fa,(1.-d as f32/4450.).max(0.).powi(3)*0.12);
        if d<15*15 && (x-704).pow(2)+(y-98).pow(2)>14*14 {px[i]=0xd0f2ef;}
    }}
    let ranges:&[(&[(usize,i32)],u32,u32)]=&[
        (&[(0,238),(76,202),(122,244),(175,229),(268,306),(351,291),(400,320),(486,298),(544,318),(620,265),(657,276),(761,192),(810,234),(864,206)],0x3d5576,0x8197b0),
        (&[(0,289),(38,275),(100,240),(145,282),(172,274),(230,309),(290,292),(367,333),(438,342),(523,322),(593,283),(628,299),(703,252),(738,272),(808,226),(864,280)],0x253856,0x526987),
        (&[(0,272),(89,302),(131,286),(220,334),(262,322),(370,356),(458,355),(542,343),(620,317),(667,319),(756,275),(810,300),(864,277)],0x182940,0x263e54),
    ];
    for (layer,&(points,shade,light)) in ranges.iter().enumerate() {
        let seed=layer as u32*290+42;
        for x in 0..W {
            let y0=ridge(x,points,seed) as usize;
            for y in y0..369 {
                let k=y-y0;
                let side=ridge((x+5).min(W-1),points,seed) - ridge(x.saturating_sub(5),points,seed);
                let face=if x<430 { side } else {-side};
                let streak=noise(x+k/2,11,seed+33)*9. + noise(x+k/3,4,seed)*6.;
                let intensity=if face as f32+streak>2.0 {0.68} else {0.08};
                let t=if layer<2 && y0<275 && k<((279-y0)/3) && face as f32+streak>1. {1.} else {intensity};
                px[y*W+x]=mix(shade,light,t*(1.-k as f32/115.).max(0.));
            }
        }
    }
    // Reflected peaks, horizontal ripples and near-shore silhouettes.
    for y in 369..H {
        let depth=y-369;
        for x in 0..W {
            let jitter=random((y*W+x/13) as u32)%11;
            let src=(368-depth/2-jitter as usize)*W+x;
            let water=mix(px[src],0x6095b8,0.63-depth as f32/300.);
            let glint=((x as i32-433).abs() as f32/110.).min(1.);
            let c=mix(water,0xf2ba96,(1.-glint)*(0.16+0.28*jitter as f32/11.));
            let r=random((y*119+x/17) as u32);
            let c=if r%7==1 {mix(c,0xa5c7d5,0.14)}else{c};
            px[y*W+x]=mix(c,0x0b1525,depth as f32/126.);
        }
    }
    for (n,col) in [0x142236,0x0b1625,0x080e19].into_iter().enumerate() {
        for x in 0..W {
            let d=x.min(W-1-x);
            let limit=[378,318,244][n] + if x>440 { 25 } else {0};
            if d>=limit {continue;}
            let slope=d as f32/limit as f32;
            let base=[296,327,387][n]+(slope*[78.,86.,105.][n]) as i32
                +(noise(x,63,80+n as u32)*16.+noise(x,17,92)*6.) as i32;
            // Each rocky shore recedes toward the distant valley. Let the lake
            // widen in the foreground and break up its edge with reflections.
            let near=1.-slope;
            let shore=([377.,410.,462.][n]+near.powi(2)*[39.,72.,195.][n]
                +noise(x,44,622+n as u32)*5.+noise(x,9,324)*1.8) as usize;
            let start=(base as usize).min(shore);
            for y in start..shore.min(H) {px[y*W+x]=col;}
            for y in shore..(shore+31).min(H){
                let strength=(1.-(y-shore) as f32/31.)*(0.6+noise(x+y*6,23,36)*0.44);
                px[y*W+x]=mix(px[y*W+x],col,strength);
            }
            let r=random((x+n*1020) as u32);
            if r%[3,6,10][n]==0 {
                let h=(5.+(r%[24,57,121][n]) as f32*(1.-slope)) as i32;
                pine(&mut px,x as i32,start as i32+1,h,col);
            }
        }
    }
    px
}

#[cfg(test)]
mod tests{
    #[test] fn wallpaper_size_and_variation(){
        let p=super::render();
        assert_eq!(p.len(),super::W*super::H);
        assert_ne!(p[0],p[super::W*360+430]);
    }
}
