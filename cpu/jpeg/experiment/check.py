from cases import *
def verify():
    suite=Suite()
    for photo,data in zip(photos,inputs()):
        print(photo,len(data),digest(data))
        for d in (2,4,8):
            src=cv.imdecode(data,dec[d])
            packed=suite.filter(src,d,'packed').copy()
            bgra=suite.filter(src,d,'bgra').copy()
            # Independent exact check of reduction including guard cells and partial bottom tile
            expanded=cv.resize(src,(W,H),interpolation=cv.INTER_NEAREST)
            expected=suite.filter(expanded,1,'prior')
            delta=cv.norm(packed,expected,cv.NORM_INF)
            assert delta==0 and np.array_equal(packed,bgra[:,:,:3])
            assert np.array_equal(encode(packed),encode(bgra))
            print('full output max delta',d,delta)
    suite.close()
if __name__=='__main__':verify()
