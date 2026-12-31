using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;

public static class LoomImage
{
    static int Clamp(int x, int max) { return Math.Min(max, Math.Max(0, x)); }
    static byte Byte(double x) { return (byte)Clamp((int)(x + .5), 255); }

    static Bitmap Clean(Bitmap src)
    {
        int w = src.Width, h = src.Height;
        var rect = new Rectangle(0, 0, w, h);
        var fmt = PixelFormat.Format32bppArgb;
        var result = new Bitmap(w, h, fmt);
        byte[] rgb = new byte[4*w*h], lum = new byte[w*h];
        var data = src.LockBits(rect, ImageLockMode.ReadOnly, fmt);
        try { Marshal.Copy(data.Scan0, rgb, 0, rgb.Length); }
        finally { src.UnlockBits(data); }
        for (int p=0; p<lum.Length; p++)
            lum[p] = (byte)((29*rgb[4*p]+150*rgb[4*p+1]+77*rgb[4*p+2]+128)>>8);

        // A joint bilateral filter smooths chroma more strongly than luminance.
        // Use the unmodified luma guide across both passes.
        double[] range = new double[256];
        for (int i=0; i<256; i++) range[i] = Math.Exp(-i*i/288.0);
        int[] kernel = {1,4,6,4,1};
        byte[] output = new byte[rgb.Length];
        for (int pass=0; pass<2; pass++) {
            for (int y=0; y<h; y++) for (int x=0; x<w; x++) {
                int p = y*w+x;
                double r=0, g=0, b=0, sum=0;
                for (int k=-2; k<=2; k++) {
                    int q = pass==0 ? y*w+Clamp(x+k,w-1) : Clamp(y+k,h-1)*w+x;
                    double weight = kernel[k+2]*range[Math.Abs(lum[p]-lum[q])];
                    sum+=weight;
                    b+=weight*rgb[q*4]; g+=weight*rgb[q*4+1]; r+=weight*rgb[q*4+2];
                }
                double delta = (29*(rgb[p*4]-b/sum)+150*(rgb[p*4+1]-g/sum)+77*(rgb[p*4+2]-r/sum))/256;
                double keep = lum[p]<70 ? .25 : .42;
                output[p*4]=Byte(b/sum+keep*delta);
                output[p*4+1]=Byte(g/sum+keep*delta);
                output[p*4+2]=Byte(r/sum+keep*delta);
                output[p*4+3]=rgb[p*4+3];
            }
            var tmp = rgb; rgb = output; output = tmp;
        }
        // Limit edge contrast and skip low-amplitude texture to avoid boosting noise.
        for(int p=0; p<lum.Length; p++)
            lum[p]=(byte)((29*rgb[p*4]+150*rgb[p*4+1]+77*rgb[p*4+2]+128)>>8);
        for (int y=2; y<h-2; y++) for(int x=2; x<w-2; x++) {
            int p=y*w+x;
            double d = lum[p]-(lum[p-2]+lum[p+2]+lum[p-2*w]+lum[p+2*w])*.25;
            double boost = Math.Sign(d)*Math.Min(10, .48*Math.Max(0,Math.Abs(d)-3));
            for(int c=0;c<3;c++) rgb[4*p+c]=Byte(rgb[4*p+c]+boost);
        }
        data=result.LockBits(rect,ImageLockMode.WriteOnly,fmt);
        try { Marshal.Copy(rgb,0,data.Scan0,rgb.Length); }
        finally { result.UnlockBits(data); }
        return result;
    }

    static Bitmap Scale(Bitmap src)
    {
        var dst = new Bitmap(src.Width*2,src.Height*2);
        using(var g=Graphics.FromImage(dst))
        using(var attr=new ImageAttributes()) {
            attr.SetWrapMode(WrapMode.TileFlipXY);
            g.InterpolationMode=InterpolationMode.HighQualityBicubic;
            g.PixelOffsetMode=PixelOffsetMode.Half;
            g.DrawImage(src,new Rectangle(0,0,dst.Width,dst.Height),0,0,src.Width,src.Height,GraphicsUnit.Pixel,attr);
        }
        return dst;
    }

    public static void Process(string file,string prefix)
    {
        string full=prefix+"-2x.png", compare=prefix+"-compare.png";
        if(File.Exists(full)||File.Exists(compare)) throw new IOException("Output exists: "+prefix);
        using(var src=new Bitmap(file))
        using(var clean=Clean(src))
        using(var scaled=Scale(clean)) {
            scaled.Save(full,ImageFormat.Png);
            using(var baseline=Scale(src))
            using(var pair=new Bitmap(scaled.Width*2,scaled.Height))
            using(var g=Graphics.FromImage(pair)) {
                g.DrawImageUnscaled(baseline,0,0);
                g.DrawImageUnscaled(scaled,scaled.Width,0);
                pair.Save(compare,ImageFormat.Png);
            }
        }
    }
}
