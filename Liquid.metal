#include <metal_stdlib>
using namespace metal;

// A seamless, backlit liquid material. The chart clips this to its real
// measurements. The texture adds no waves or artificial data points.
kernel void renderLiquid(texture2d<float, access::write> output [[texture(0)]],
                         uint2 pixel [[thread_position_in_grid]]) {
    float2 uv = (float2(pixel) + .5f) / float2(output.get_width(), output.get_height());
    float x = 6.283185f * uv.x, y = uv.y;
    float a = sin(4*x + 5*y + sin(x*3 - 7*y));
    float b = cos(7*x + 3*a + 4*y);
    float c = sin(3*x + 8*y + .7f*b);
    float drift = sin(17*x + 2.8f*c - 9*y + .9f*a);
    float caustic = exp(-12.f * abs(.7f*sin(8*x + 2*a + 4*y) + .3f*b + .18f*drift));
    float3 pigment = mix(float3(.94f,.023f,.108f), float3(.39f,.0f,.074f), y);
    pigment *= .96f + .096f*a + .062f*c + .05f*b;
    pigment += float3(.19f,.019f,.027f) * caustic * (.57f + .43f*c);
    float alpha = .95f - .45f*y*y;
    output.write(float4(saturate(pigment) * alpha, alpha), pixel);
}
