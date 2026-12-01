#include <stdint.h>
#include <stdlib.h>
typedef struct { int x,y,w,h; uint32_t bits[8]; float leaf[2]; } Stump;
typedef struct { int end; float threshold; } Stage;
#include "AnimeWeights.h"

// One grayscale pyramid level. Integral-image sums evaluate the eight LBP comparisons.
int animeWindows(const uint8_t *gray,int w,int h,int *xy,int capacity) {
    if(w<24 || h<24 || w>512 || h>512) return 0;
    int pitch=w+1, count=0;
    int *sum=calloc((w+1)*(h+1),sizeof(int));
    if(!sum) return 0;
    for(int y=0;y<h;y++) {
        int row=0;
        for(int x=0;x<w;x++) {
            row+=gray[y*w+x];
            sum[(y+1)*pitch+x+1]=row+sum[y*pitch+x+1];
        }
    }
    const int dx[]={0,1,2,2,2,1,0,0},dy[]={0,0,0,1,2,2,2,1};
    for(int y=0;y<=h-24;y+=2) for(int x=0;x<=w-24;x+=2) {
        int k=0, ok=1;
        for(unsigned stage=0;stage<sizeof(stages)/sizeof(*stages);stage++) {
            float score=0;
            for(;k<stages[stage].end;k++) {
                const Stump *s=&stumps[k];
                const int *p=sum+(y+s->y)*pitch+x+s->x;
                int a=s->w,b=s->h*pitch;
                const int *c=p+a+b;
                int center=c[0]+c[a+b]-c[a]-c[b], code=0;
                for(int j=0;j<8;j++) {
                    c=p+dx[j]*a+dy[j]*b;
                    code=(code<<1)|(c[0]+c[a+b]-c[a]-c[b]>=center);
                }
                score+=s->leaf[(s->bits[code>>5] & (1u<<(code&31))) ? 0 : 1];
            }
            if(score<stages[stage].threshold-1e-5f) {ok=0;break;}
        }
        if(ok && count<capacity) {xy[count*2]=x;xy[count*2+1]=y;count++;}
    }
    free(sum); return count;
}
